-- RE4 Coop: armadilhas iguais nos dois jogos.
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
-- Armadilha de urso (chainsaw.GmLegHoldTrap): quando fecha no jogo de um (alguem pisou, atirou, inimigo caiu),
-- fecha tambem no jogo do outro (rotina Close do jogo + som de fechar). Fica salva pelo proprio jogo (GmFlag do registro).
-- Bomba de laser (chainsaw.GmSensorBomb): quando explode no jogo de um, explode no mesmo lugar no jogo do outro.
-- Se a armadilha do parceiro nao estiver carregada aqui (longe), o registro dela no GimmickManager
-- recebe a marca de "ja usada", e ela ja aparece fechada quando voce chegar la.
-- No pacote: campo "ar" = { {n, id, tipo}, ... } por 2 s. tipo: "f" urso fechou, "b" bomba explodiu, "d" bomba desarmada.
local TIPOS = { "chainsaw.GmLegHoldTrap", "chainsaw.GmSensorBomb" }
local ligado = true
local quadro = 0
local seq = os.time() * 10
local saida = {}            -- eventos seus { n, id, k, t }
local anterior = {}         -- id -> estado visto ("aberta"/"fechada" ou rotina da bomba)
local aplicado = {}         -- id -> os.clock() de quando aplicamos um evento do parceiro (nao reenviar)
local pendentes = {}        -- id -> { tipo, hora }: eventos do parceiro ainda nao aplicados
local cache, cache_q = {}, -9999
local conferir = {}         -- ursos fechados pelo co-op: se a rotina nao fechar em 1,5 s, fecha direto
local SND_FECHAR = 2479294944 -- GmLegHoldTrap.SND_DF_TRAP_CLOSE
local ultimo_n, ultimo_seq_remoto = nil, -1
local feitas, enviadas = 0, 0
local ids_recusados, pend_recusados = 0, 0 -- correcao auditoria: recusas do pacote do parceiro (id invalido / pendentes cheios)
local txt = "armadilhas: aguardando"
local log = {}
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 80 then table.remove(log, 1) end; coop_log_gravar("coop/armadilhas_log.json", log) end

function coop_armadilhas_ligado(v) if v ~= nil then ligado = v end; return ligado end

local function cena() return sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()") end
local function id_de(o) local ok, s = pcall(function() return o:call("get_ID"):call("ToString()") end); return ok and s or nil end

-- armadilhas carregadas agora: { o, id, urso }
local function armadilhas()
    if quadro - cache_q < 60 then return cache end
    cache_q = quadro
    local r = {}
    for _, tn in ipairs(TIPOS) do
        local comps = cena():call("findComponents(System.Type)", sdk.typeof(tn))
        for _, c in ipairs(comps and comps:get_elements() or {}) do
            local id = id_de(c)
            if id then r[#r + 1] = { o = c, id = id, urso = (tn == "chainsaw.GmLegHoldTrap") } end
        end
    end
    cache = r
    return r
end

local function estado(a)
    if a.urso then return a.o:call("getGmFlag") and "fechada" or "aberta" end
    return tonumber(a.o:get_field("_Routine")) or 0
end

local function mandar(id, k, por)
    seq = seq + 1
    saida[#saida + 1] = { n = seq, id = id, k = k, t = os.clock() }
    enviadas = enviadas + 1
    L("voce: " .. id .. " " .. k .. " (" .. por .. ")")
end

function coop_lista_armadilhas()
    local agora, l, nova = os.clock(), {}, {}
    for _, e in ipairs(saida) do
        if agora - e.t < 2.0 then nova[#nova + 1] = e; l[#l + 1] = { e.n, e.id, e.k } end
    end
    saida = nova
    return #l > 0 and l or nil
end

-- registro do GimmickManager (para armadilha que nao esta carregada aqui)
local function marcar_registro(id)
    local gm = sdk.get_managed_singleton("chainsaw.GimmickManager")
    local col = gm and gm:get_field("_Context")
    local ok, en = pcall(function() return col:call("get_Values"):call("GetEnumerator") end)
    local i = 0
    while ok and en and en:call("MoveNext") and i < 8000 do
        i = i + 1
        local v = en:call("get_Current")
        if v and id_de(v) == id then
            if v:call("getGmFlag") then return "ja estava" end
            v:call("setGmFlag", true)
            return "registro marcado"
        end
    end
    return nil
end

-- aplica um evento do parceiro; vivo = evento acabou de chegar (bomba explode de verdade)
local function aplicar(id, k, vivo)
    for _, a in ipairs(armadilhas()) do
        if a.id == id then
            aplicado[id] = os.clock()
            if a.urso and k == "f" then
                if a.o:call("getGmFlag") then return "ja fechada" end
                -- rotina "Close" do proprio jogo (animacao) + o som de fechar, que a rotina nao toca sozinha
                local okr = pcall(function() a.o:set_field("_Rno", 0); a.o:set_field("_Routine", 2) end)
                pcall(function() a.o:get_field("_Snd"):call("trigger(System.UInt32)", SND_FECHAR) end)
                conferir[#conferir + 1] = { o = a.o, id = id, ate = os.clock() + 1.5 }
                anterior[id] = "fechada"
                return okr and "fechei" or "fechei (reserva)"
            elseif not a.urso then
                local r = tonumber(a.o:get_field("_Routine")) or 0
                if r ~= 0 then return "bomba ja usada (" .. r .. ")" end
                if k == "b" and vivo then
                    a.o:set_field("_Rno", 0); a.o:set_field("_Routine", 1) -- Bomb: explode aqui tambem
                    anterior[id] = 1
                    return "explodi"
                else
                    a.o:set_field("_Rno", 0); a.o:set_field("_Routine", 3) -- Release: desarma sem explodir
                    anterior[id] = 3
                    return "desarmei"
                end
            end
            return "tipo nao bate"
        end
    end
    local r = marcar_registro(id)
    if r then return r end
    return nil -- nao achei: fica pendente
end
function coop_armadilhas_aplicar(id, k) return aplicar(id, k, true) end -- para teste

local function receber(id, k)
    -- correcao auditoria: id do parceiro so passa se for string de ate 128 chars: o marcar_registro
    -- grava GmFlag que fica no save, e o pendentes guarda o id enquanto a sessao durar
    if type(id) ~= "string" or #id > 128 then
        ids_recusados = ids_recusados + 1
        L("parceiro: id invalido recusado (tipo " .. type(id) .. ")")
        return
    end
    local ok, r = pcall(aplicar, id, k, true)
    if ok and r then feitas = feitas + 1; L("parceiro: " .. id .. " " .. k .. " -> " .. r); return end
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
    pendentes[id] = { k, os.clock() }
    L("parceiro: " .. id .. " " .. k .. " -> pendente " .. (ok and "" or tostring(r)))
end

local function olhar()
    local agora = os.clock()
    for _, a in ipairs(armadilhas()) do
        local ok, e = pcall(estado, a)
        if ok then
            local antes = anterior[a.id]
            if antes ~= nil and antes ~= e and not (aplicado[a.id] and agora - aplicado[a.id] < 5) then
                if a.urso and antes == "aberta" and e == "fechada" then mandar(a.id, "f", "urso fechou")
                elseif not a.urso and antes == 0 and (e == 2 or e == 3) then mandar(a.id, "d", "bomba desarmada")
                elseif not a.urso and antes == 0 and (e == 1 or e == 4) then mandar(a.id, "b", "bomba explodiu") end
            end
            anterior[a.id] = e
        else
            cache_q = -9999 -- objeto sumiu: refaz a lista
        end
    end
end

re.on_frame(function()
    quadro = quadro + 1
    if quadro % 10 ~= 5 then return end
    local ok, e = pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        if not (cm and cm:call("getPlayerContextRef")) then anterior = {}; cache_q = -9999; return end
        olhar()
        if #conferir > 0 then
            local resta = {}
            for _, c in ipairs(conferir) do
                if os.clock() >= c.ate then
                    pcall(function()
                        if not c.o:call("getGmFlag") then c.o:call("requestSetClosed()"); L("reserva: " .. c.id .. " fechado direto") end
                    end)
                else resta[#resta + 1] = c end
            end
            conferir = resta
        end
        -- eventos novos do parceiro
        if ligado and coop_ler_remoto and coop_remoto_seq and coop_remoto_seq ~= ultimo_seq_remoto then
            ultimo_seq_remoto = coop_remoto_seq
            local r = coop_ler_remoto()
            local lista = r and r.ar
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
                        receber(ev[2], tostring(ev[3]))
                        atendidas = atendidas + 1
                    end
                end
            end
        end
        -- pendentes: tenta de novo a cada 2 s (armadilha pode ter carregado)
        if quadro % 120 == 5 then
            for id, pe in pairs(pendentes) do
                local ok2, r = pcall(aplicar, id, pe[1], false)
                if ok2 and r then pendentes[id] = nil; feitas = feitas + 1; L("pendente " .. id .. " " .. pe[1] .. " -> " .. r)
                elseif os.clock() - pe[2] > 900 then pendentes[id] = nil end -- correcao auditoria: desiste depois de 15 min (padrao do coop_animais)
            end
        end
        txt = string.format("armadilhas: %d enviadas, %d do parceiro aplicadas", enviadas, feitas)
        if ids_recusados + pend_recusados > 0 then txt = txt .. string.format(" (%d recusados)", ids_recusados + pend_recusados) end
    end)
    if not ok then txt = "armadilhas erro: " .. tostring(e) end
end)

re.on_frame(function()
    if not coop_hud_limpo then draw.text(txt, 20, 222, 0xFF8AD0FF) end
end)

coop_extras = coop_extras or {}
coop_extras.ar = coop_lista_armadilhas
L("script carregado")

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    anterior, aplicado, pendentes, conferir = {}, {}, {}, {}
    cache, cache_q = {}, -9999
end
