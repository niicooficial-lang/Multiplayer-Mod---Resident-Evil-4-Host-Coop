-- RE4 Coop: animais iguais nos dois jogos.
-- v79: registros (logs) gravados no maximo a cada 2 s, todos juntos, em vez de a cada linha nova (cada gravacao
-- de arquivo custa ~1 ms no quadro; no meio do tiroteio eram varias por segundo)
if not coop_log_gravar then
    local pend, ult = {}, 0
    function coop_log_gravar(arq, t) pend[arq] = t end
    re.on_frame(function()
        if next(pend) == nil then return end
        local a = os.clock()
        if a - ult < 2 then return end
        ult = a
        for arq, t in pairs(pend) do pcall(json.dump_file, arq, t, -1) end
        pend = {}
    end)
end
-- Corvo, galinha, morcego, rato e peixe sao "gimmicks" do jogo (chainsaw.GmAnimal), fora da lista de inimigos,
-- entao o coop_inimigos nao via eles. Aqui: quando um morre no jogo de um, morre tambem no jogo do outro,
-- com um golpe igual ao de um tiro de verdade (cai e solta o item sorteado dele, como se voce tivesse matado).
-- O golpe e copiado do ultimo tiro que voce deu em qualquer coisa (bicho, inimigo, barril); antes do primeiro tiro,
-- ou se o golpe falhar, o bicho so some (rotina Dead + marca de morto + escondido). Se o animal nao estiver carregado no outro PC (longe),
-- o registro dele no GimmickManager recebe a marca de morto, e ele ja nao aparece quando voce chegar la.
-- Os animais que o jogo trata como inimigo (tipos ch8, KindID 811xx) ja vao pelo coop_inimigos (vida e morte).
-- Animal sem codigo do jogo (varios corvos, galinhas e ratos): chave = hash da pasta + nome do objeto, e so vale
-- se o animal estiver a ate 30 m do ponto onde morreu no outro PC.
-- No pacote: campo "an" = { {n, chave, x, z}, ... } por 2 s.
local ligado = true
local quadro = 0
local seq = os.time() * 10
local saida = {}            -- eventos seus { n, id, t }
local anterior = {}         -- id -> true (morto) / false (vivo)
local visto_vivo = {}       -- id -> quadro em que foi visto vivo pela primeira vez (so manda morte depois de 5 s vivo)
local aplicado = {}         -- id -> os.clock() de quando aplicamos uma morte do parceiro (nao reenviar)
local pendentes = {}        -- id -> { x, z, t }: mortes do parceiro ainda nao aplicadas
local conferir = {}         -- mortes aplicadas: se em 1 s o animal ainda nao conta como morto, esconde de novo
local cache, cache_q = {}, -9999
local ultimo_n, ultimo_seq_remoto = nil, -1
local feitas, enviadas = 0, 0
local ids_recusados, pend_recusados = 0, 0 -- correcao auditoria: recusas do pacote do parceiro (id invalido / pendentes cheios)
local txt = "animais: aguardando"
local log = {}
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 80 then table.remove(log, 1) end; coop_log_gravar("coop/animais_log.json", log) end

-- rotina "Die" e "Dead" de cada tipo (enum RoutineType de cada classe)
local ROTINA = {
    GmCrow = { 7, 8 }, GmChicken = { 6, 7 }, GmBat = { 2, 3 }, GmMouse = { 6, 7 }, GmFish = { 4, 5 },
}

function coop_animais_ligado(v) if v ~= nil then ligado = v end; return ligado end

-- v4: modelo de golpe. Copia (na hora) o DamageInfo de um tiro de verdade: primeiro de um bicho, senao de qualquer coisa.
local modelo, modelo_de = nil, nil
local function guardar_modelo(ptr, de)
    local info = sdk.to_managed_object(ptr)
    if not info then return end
    local novo = sdk.create_instance("chainsaw.HitController.DamageInfo")
    if not novo then return end
    novo = novo:add_ref()
    novo:call("copy(chainsaw.HitController.DamageInfo)", info)
    if (novo:call("get_Damage") or 0) <= 0 then return end
    modelo, modelo_de = novo, de
end
function coop_animais_esquecer_modelo() modelo, modelo_de = nil, nil end -- para teste
function coop_animais_modelo() return modelo_de end
pcall(function()
    local m = sdk.find_type_definition("chainsaw.GmAnimal"):get_method("onHitDamage(chainsaw.HitController.DamageInfo)")
    sdk.hook(m, function(args)
        if modelo_de == "bicho" then return end
        pcall(guardar_modelo, args[3], "bicho")
    end, function(r) return r end)
end)
pcall(function()
    local m = sdk.find_type_definition("chainsaw.HitController"):get_method("callbackDamageHit(chainsaw.HitController.DamageInfo)")
    sdk.hook(m, function(args)
        if modelo then return end
        pcall(guardar_modelo, args[3], "outro")
    end, function(r) return r end)
end)

local function cena() return sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()") end
local function id_de(o) local ok, s = pcall(function() return o:call("get_ID"):call("ToString()") end); return ok and s or nil end
local function hash(t)
    local h = 5381
    for i = 1, #t do h = (h * 33 + t:byte(i)) % 4294967296 end
    return string.format("h%08X", h)
end
-- chave sem codigo: pasta + nome do objeto (iguais nos dois PCs), em hash para ir so com letras e numeros
local function chave_sem_id(o)
    local ok, k = pcall(function()
        local g = o:call("get_GameObject")
        local f = g:call("get_Folder")
        return (f and f:call("get_Path") or "") .. "/" .. g:call("get_Name")
    end)
    return ok and k and hash(k) or nil
end

-- animais carregados agora: { o, id, tipo }
local function animais()
    if quadro - cache_q < 60 then return cache end
    cache_q = quadro
    local r = {}
    local comps = cena():call("findComponents(System.Type)", sdk.typeof("chainsaw.GmAnimal"))
    local vistos = {}
    for _, c in ipairs(comps and comps:get_elements() or {}) do
        local id = id_de(c)
        local sem = false
        if not id then
            id, sem = chave_sem_id(c), true
            if id then
                vistos[id] = (vistos[id] or 0) + 1
                if vistos[id] > 1 then id = id .. "_" .. vistos[id] end
            end
        end
        if id then
            local tipo = "?"
            pcall(function() tipo = c:get_type_definition():get_name() end)
            r[#r + 1] = { o = c, id = id, tipo = tipo, sem = sem }
        end
    end
    cache = r
    return r
end

local function morto(a)
    local ok, v = pcall(function() return a.o:call("get_IsDead") end)
    if ok and v ~= nil then return v == true end
    return a.o:call("getGmFlag") == true
end

local function pos(a)
    local ok, q = pcall(function() return a.o:call("get_GameObject"):call("get_Transform"):call("get_Position") end)
    if ok and q then return q.x, q.z end
end

local function mandar(a)
    local id, tipo = a.id, a.tipo
    local x, z = pos(a)
    seq = seq + 1
    saida[#saida + 1] = { n = seq, id = id, t = os.clock(), x = x and math.floor(x * 10) / 10, z = z and math.floor(z * 10) / 10 }
    enviadas = enviadas + 1
    L("voce: " .. id .. " " .. tipo .. " morreu")
end

function coop_lista_animais()
    local agora, l, nova = os.clock(), {}, {}
    for _, e in ipairs(saida) do
        if agora - e.t < 2.0 then nova[#nova + 1] = e; l[#l + 1] = { e.n, e.id, e.x, e.z } end
    end
    saida = nova
    return #l > 0 and l or nil
end

-- registro do GimmickManager (animal que nao esta carregado aqui)
local function marcar_registro(id)
    local gm = sdk.get_managed_singleton("chainsaw.GimmickManager")
    local col = gm and gm:get_field("_Context")
    local ok, en = pcall(function() return col:call("get_Values"):call("GetEnumerator") end)
    local i = 0
    while ok and en and en:call("MoveNext") and i < 8000 do
        i = i + 1
        local v = en:call("get_Current")
        if v and id_de(v) == id then
            if v:call("getGmFlag") then return "registro ja marcado" end
            v:call("setGmFlag", true)
            return "registro marcado"
        end
    end
    return nil
end

local function por_rotina(a, qual)
    local r = ROTINA[a.tipo]
    if not r then return false end
    local v = r[qual]
    pcall(function() a.o:call("set_Rno0", 0) end)
    if not pcall(function() a.o:call("set_Routine", v) end) then
        return pcall(function() a.o:set_field("_Routine", v) end)
    end
    return true
end

-- some com o animal direto (reserva): rotina Dead, marca de morto e esconde
local function sumir(a)
    por_rotina(a, 2)
    if not a.sem then pcall(function() marcar_registro(a.id) end) end
    pcall(function() a.o:call("get_GameObject"):call("set_DrawSelf", false) end)
end

-- golpe igual a um tiro: o bicho morre pelo proprio jogo (queda, som, item sorteado)
local function golpear(a)
    if not modelo then return false end
    -- correcao auditoria: o DamageInfo guardado pode apontar para objeto de cena descarregada;
    -- se a copia falhar, zera o modelo (recaptura no proximo tiro de verdade) e o bicho vai
    -- pelo caminho de reserva (sumir), sem abortar quem chamou
    local ok, info = pcall(function()
        local i = sdk.create_instance("chainsaw.HitController.DamageInfo"):add_ref()
        i:call("copy(chainsaw.HitController.DamageInfo)", modelo)
        return i
    end)
    if not ok then modelo, modelo_de = nil, nil; return false end
    return pcall(function()
        pcall(function() info:call("set_Damage", math.max(info:call("get_Damage") or 0, 999)) end)
        pcall(function() info:call("set_IsKill", true) end)
        pcall(function() info:set_field("<DamageGameObject>k__BackingField", a.o:call("get_GameObject")) end)
        a.o:call("onHitDamage(chainsaw.HitController.DamageInfo)", info)
    end)
end

local function aplicar(id, x, z)
    for _, a in ipairs(animais()) do
        if a.id == id then
            if a.sem and x and z then
                local ax, az = pos(a)
                if ax and (ax - x) ^ 2 + (az - z) ^ 2 > 900 then return nil end -- outro animal com o mesmo nome: espera
            end
            aplicado[id] = os.clock()
            if morto(a) then return "ja estava morto" end
            anterior[id] = true
            -- v4: golpe igual a um tiro (morre e solta o item sorteado). Sem modelo ou se falhar: some direto.
            -- (a rotina Die sozinha fazia o corvo levantar voo; por isso nao e usada)
            if golpear(a) then
                conferir[#conferir + 1] = { a = a, ate = os.clock() + 1.5 }
                return "morreu pelo golpe (" .. a.tipo .. ", modelo " .. tostring(modelo_de) .. ")"
            end
            sumir(a)
            conferir[#conferir + 1] = { a = a, ate = os.clock() + 1.0 }
            return "sumiu (" .. a.tipo .. ", sem golpe; modelo " .. tostring(modelo_de) .. ")"
        end
    end
    if id:sub(1, 1) == "h" then return nil end -- sem codigo: nao tem registro, espera carregar
    local r = marcar_registro(id)
    if r then return r end
    return nil -- nao achei: fica pendente
end
function coop_animais_aplicar(id, x, z) return aplicar(id, x, z) end -- para teste

local function receber(id, x, z)
    -- correcao auditoria: id do parceiro so passa se for string de ate 128 chars: o marcar_registro
    -- grava GmFlag que fica no save, e o pendentes guarda o id ate achar o animal (desiste aos 15 min)
    if type(id) ~= "string" or #id > 128 then
        ids_recusados = ids_recusados + 1
        L("parceiro: id invalido recusado (tipo " .. type(id) .. ")")
        return
    end
    local ok, r = pcall(aplicar, id, x, z)
    if ok and r then feitas = feitas + 1; L("parceiro: " .. id .. " -> " .. r); return end
    if pendentes[id] == nil then
        -- correcao auditoria: no maximo 64 pendentes distintos (pacote forjado nao enche a memoria)
        local n = 0
        for _ in pairs(pendentes) do n = n + 1 end
        if n >= 64 then
            pend_recusados = pend_recusados + 1
            L("parceiro: pendentes cheios, descartei " .. id)
            return
        end
    end
    pendentes[id] = { x, z, os.clock() }
    L("parceiro: " .. id .. " -> pendente " .. (ok and "" or tostring(r)))
end

local function olhar()
    local agora = os.clock()
    for _, a in ipairs(animais()) do
        local ok, m = pcall(morto, a)
        if ok then
            local antes = anterior[a.id]
            if m == false and not visto_vivo[a.id] then visto_vivo[a.id] = quadro end
            -- v3: ao carregar a area o jogo mostra o animal "vivo" por um instante antes de ler a marca de morto;
            -- so conta como morte nova se ele ficou vivo pelo menos 5 s
            if antes == false and m == true and not (aplicado[a.id] and agora - aplicado[a.id] < 5)
                and visto_vivo[a.id] and quadro - visto_vivo[a.id] > 300 then
                mandar(a)
            end
            anterior[a.id] = m
        else
            cache_q = -9999 -- objeto sumiu: refaz a lista
        end
    end
end

re.on_frame(function()
    quadro = quadro + 1
    if quadro % 10 ~= 7 then return end
    local ok, e = pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        if not (cm and cm:call("getPlayerContextRef")) then anterior = {}; visto_vivo = {}; cache_q = -9999; return end
        olhar()
        if #conferir > 0 then
            local resta = {}
            for _, c in ipairs(conferir) do
                if os.clock() >= c.ate then
                    local okm, m = pcall(morto, c.a)
                    if okm and not m then pcall(sumir, c.a); L("reserva: " .. c.a.id .. " nao morreu, sumiu direto") end
                else resta[#resta + 1] = c end
            end
            conferir = resta
        end
        -- mortes novas do parceiro
        if ligado and coop_ler_remoto and coop_remoto_seq and coop_remoto_seq ~= ultimo_seq_remoto then
            ultimo_seq_remoto = coop_remoto_seq
            local r = coop_ler_remoto()
            local lista = r and r.an
            if type(lista) == "table" and #lista > 0 then
                local maior = (type(lista[#lista]) == "table" and lista[#lista][1]) or 0
                if not ultimo_n or maior < ultimo_n then ultimo_n = 0 end
                local atendidas = 0
                for _, ev in ipairs(lista) do
                    if type(ev) == "table" and type(ev[1]) == "number" and ev[1] > ultimo_n and type(ev[2]) == "string" then
                        -- correcao auditoria: no maximo 8 eventos novos por quadro; so avanca a marca do que
                        -- foi atendido, e o que sobra o parceiro reenvia na janela de 2 s
                        if atendidas >= 8 then break end
                        ultimo_n = ev[1]
                        receber(ev[2], tonumber(ev[3]), tonumber(ev[4]))
                        atendidas = atendidas + 1
                    end
                end
            end
        end
        -- pendentes: tenta de novo a cada 2 s (animal pode ter carregado)
        if quadro % 120 == 7 then
            for id, pe in pairs(pendentes) do
                local ok2, r = pcall(aplicar, id, pe[1], pe[2])
                if ok2 and r then pendentes[id] = nil; feitas = feitas + 1; L("pendente " .. id .. " -> " .. r)
                elseif os.clock() - pe[3] > 900 then pendentes[id] = nil end -- desiste depois de 15 min
            end
        end
        txt = string.format("animais: %d mortes enviadas, %d do parceiro aplicadas", enviadas, feitas)
        if ids_recusados + pend_recusados > 0 then txt = txt .. string.format(" (%d recusados)", ids_recusados + pend_recusados) end
    end)
    if not ok then txt = "animais erro: " .. tostring(e) end
end)

re.on_frame(function()
    if not coop_hud_limpo then draw.text(txt, 20, 242, 0xFF9AE6B4) end
end)

-- teste sozinho: coop_animais_teste() mata o animal vivo mais perto do Leon (ate 25 m) como se o parceiro tivesse matado
function coop_animais_teste()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    local p = cm:call("getPlayerContextRef"):call("get_Position")
    cache_q = -9999
    local melhor, md = nil, 625
    for _, a in ipairs(animais()) do
        local okm, m = pcall(morto, a)
        if okm and not m then
            local q = a.o:call("get_GameObject"):call("get_Transform"):call("get_Position")
            local d = (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2
            if d < md then melhor, md = a, d end
        end
    end
    if not melhor then return "nenhum animal vivo a menos de 25 m" end
    local r = aplicar(melhor.id)
    L("teste: " .. melhor.id .. " " .. melhor.tipo .. string.format(" a %.1f m -> ", math.sqrt(md)) .. tostring(r))
    return melhor.tipo .. string.format(" a %.1f m: ", math.sqrt(md)) .. tostring(r)
end

coop_extras = coop_extras or {}
coop_extras.an = coop_lista_animais
L("script carregado")

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    anterior, visto_vivo, aplicado, pendentes, conferir = {}, {}, {}, {}, {}
    cache, cache_q = {}, -9999
    -- correcao auditoria: o DamageInfo guardado sobrevivia ao reset e podia apontar para objeto
    -- de cena ja descarregada; zera para recapturar no proximo tiro de verdade
    modelo, modelo_de = nil, nil
end
