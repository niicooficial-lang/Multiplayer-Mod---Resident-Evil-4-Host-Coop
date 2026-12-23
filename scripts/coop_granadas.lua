-- RE4 Coop v53: granadas do parceiro. Quando voce joga uma granada, o ponto e a direcao do arremesso vao no pacote.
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
-- No outro PC o jogo joga uma granada de verdade do mesmo tipo, do mesmo ponto e na mesma direcao,
-- entao ela voa, quica e explode no mesmo lugar, com o mesmo som e o mesmo efeito.
-- A animacao de jogar ja vem pela pose do parceiro.
-- Precisa ter pelo menos uma granada no inventario para o jogo conseguir montar a granada do parceiro.
local SIG_FOGO = "requestFire(via.vec3, via.Quaternion)"
local SIG_PREPARA = "requestSetupAdvance(chainsaw.ShellGeneratorBase.GenerateInfoBase, chainsaw.IShellGeneratorOwner)"
local ligado = true
local seq, saida = os.time() * 10, {}   -- { n, w, p, q, t }; comeca pela hora, para um script recarregado nunca repetir numero
local replicando = false
local ultimo_n, ultimo_seq_remoto = nil, -1
local feitas, falhas = 0, 0
local eco_ligado, eco_n = false, 0
local txt = "granadas: aguardando"
local log = {}
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 60 then table.remove(log, 1) end; coop_log_gravar("coop/granadas_log.json", log) end

function coop_granadas_ligado(v) if v ~= nil then ligado = v end; return ligado end

local function meu_corpo()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    local ctx = cm and cm:call("getPlayerContextRef")
    return ctx and ctx:call("get_BodyGameObject")
end
local function cena() return sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()") end

-- suas armas que jogam granada: { gun, gerador, w }
local function minhas_granadas()
    local r = {}
    local corpo = meu_corpo()
    if not corpo then return r end
    local eu = corpo:get_address()
    local guns = cena():call("findComponents(System.Type)", sdk.typeof("chainsaw.Gun"))
    for _, g in ipairs(guns and guns:get_elements() or {}) do
        pcall(function()
            local dono = g:get_field("<OwnerGameObject>k__BackingField")
            local ger = g:get_field("<ShellGenerator>k__BackingField")
            if dono and dono:get_address() == eu and ger and ger:get_type_definition():get_full_name() == "chainsaw.ThrowingGrenadeGenerator" then
                r[#r + 1] = { gun = g, ger = ger, w = g:get_field("<WeaponID>k__BackingField") }
            end
        end)
    end
    return r
end

-- 1) voce jogou: anota tipo, ponto e direcao
local ok_gancho, erro_gancho = pcall(function()
    local m = sdk.find_type_definition("chainsaw.ThrowingGrenadeGenerator"):get_method(SIG_FOGO)
    sdk.hook(m, function(args)
        if replicando or not ligado then return end
        pcall(function()
            local this = sdk.to_managed_object(args[2])
            if not this then return end
            local w = nil
            for _, g in ipairs(minhas_granadas()) do
                if g.ger:get_address() == this:get_address() then w = g.w end
            end
            if not w then return end -- granada de outro (Ashley, inimigo)
            local p = sdk.to_valuetype(args[3], "via.vec3")
            local q = sdk.to_valuetype(args[4], "via.Quaternion")
            -- v74: o arco da granada vem da mira de quem joga (PredictionResult). Antes o outro PC usava a mira dele,
            -- entao a granada caia em outro lugar. Agora o arco vai junto e o outro PC usa o mesmo.
            local pd = nil
            pcall(function()
                local pr = this:get_field("PredictionResult")
                if pr then
                    local hp = pr:get_field("HitPos")
                    pd = { pr:get_field("IsValid") and 1 or 0, pr:get_field("VelocityY"), pr:get_field("Gravity"), pr:get_field("HitTime"),
                        pr:get_field("DistanceXZ"), hp.x, hp.y, hp.z, this:get_field("_IsLowThrow") and 1 or 0 }
                end
            end)
            seq = seq + 1
            saida[#saida + 1] = { n = seq, w = w, p = { p.x, p.y, p.z }, q = { q.x, q.y, q.z, q.w }, t = os.clock(), pd = pd }
            L(string.format("voce jogou %d em %.2f %.2f %.2f", w, p.x, p.y, p.z))
        end)
    end, function(r) return r end)
end)

L("script carregado, gancho do arremesso: " .. (ok_gancho and "ok" or ("erro " .. tostring(erro_gancho))))

-- vai no pacote por 2 segundos (o outro lado ignora repetidas)
function coop_lista_granadas()
    local agora, l, nova = os.clock(), {}, {}
    for _, e in ipairs(saida) do
        if agora - e.t < 2.0 then nova[#nova + 1] = e; l[#l + 1] = { e.n, e.w, e.p, e.q, e.pd } end
    end
    saida = nova
    return l
end

-- v74: coloca no seu gerador de granada o arco que o parceiro mirou, e segura esse arco por meio segundo
-- (o jogo recalcula o arco pela SUA mira a cada quadro; nesse tempo o recalculo fica parado so nesse gerador)
local forcar = nil   -- { a = endereco do gerador, pd = arco, ate = os.clock() }
local function aplicar_arco(ger, pd)
    local pr = ger:get_field("PredictionResult")
    if not pr then return end
    pr:set_field("IsValid", pd[1] == 1)
    pr:set_field("VelocityY", pd[2])
    pr:set_field("Gravity", pd[3])
    pr:set_field("HitTime", pd[4])
    pr:set_field("DistanceXZ", pd[5])
    pr:set_field("HitPos", Vector3f.new(pd[6], pd[7], pd[8]))
    pcall(function() pr:set_field("ShowLine", false) end)
    pcall(function() ger:set_field("PredictionResult", pr) end) -- se for valor (struct), grava de volta
    pcall(function() ger:set_field("_IsLowThrow", pd[9] == 1) end)
end
local function hook_arco(nome, pular)
    pcall(function()
        local m = sdk.find_type_definition("chainsaw.ThrowingGrenadeGenerator"):get_method(nome)
        sdk.hook(m, function(args)
            local f = forcar
            if not f then return end
            if os.clock() > f.ate then forcar = nil; return end
            if sdk.to_int64(args[2]) ~= f.a then return end
            pcall(function() aplicar_arco(sdk.to_managed_object(args[2]), f.pd) end)
            if pular then return sdk.PreHookResult.SKIP_ORIGINAL end
        end, function(r) return r end)
    end)
end
hook_arco("updateTargetPrediction()", true)
hook_arco("lateUpdate()", false)
hook_arco("update()", false)

-- 2) o parceiro jogou: o seu jogo joga a mesma granada
local function jogar(ev)
    -- correcao auditoria: so entra granada que veio como tabela montada
    if type(ev) ~= "table" then return end
    local w, p, q = ev[2], ev[3], ev[4]
    local lista = minhas_granadas()
    local g = nil
    for _, x in ipairs(lista) do if x.w == w then g = x end end
    if not g then
        for _, x in ipairs(lista) do if x.w == 5400 then g = x end end
        g = g or lista[1]
        if g then L("voce nao tem a granada " .. tostring(w) .. ", usando a " .. tostring(g.w)) end
    end
    if not g then falhas = falhas + 1; L("parceiro jogou " .. tostring(w) .. ", mas voce nao tem granada no inventario"); return end
    local corpo = meu_corpo()
    local rot = corpo:call("get_Transform"):call("get_Rotation")
    rot.x, rot.y, rot.z, rot.w = q[1], q[2], q[3], q[4]
    replicando = true
    local pd = ev[5]
    local tem_arco = type(pd) == "table" and #pd >= 9
    local ok, e = pcall(function()
        if tem_arco then
            pcall(aplicar_arco, g.ger, pd)
            forcar = { a = g.ger:get_address(), pd = pd, ate = os.clock() + 0.5 }
        end
        local info = g.ger:call("getGenerateInfo()")
        g.ger:call(SIG_PREPARA, info, g.gun)
        g.ger:call(SIG_FOGO, Vector3f.new(p[1], p[2], p[3]), rot)
    end)
    replicando = false
    if ok then feitas = feitas + 1 else falhas = falhas + 1 end
    L(string.format("parceiro jogou %s em %.2f %.2f %.2f%s: %s", tostring(w), p[1], p[2], p[3],
        tem_arco and string.format(" (arco ate %.1f %.1f %.1f)", pd[6], pd[7], pd[8]) or " (sem arco: parceiro com versao antiga)", ok and "ok" or ("erro " .. tostring(e))))
end

re.on_frame(function()
    local ok, e = pcall(function()
        if not meu_corpo() then return end
        -- teste sozinho (F4 do coop_som): cada granada sua e jogada de novo, do mesmo ponto, 1,5 s depois
        if coop_eco or coop_parceiro_teste ~= nil then
            if not eco_ligado then eco_ligado, eco_n = true, seq end
            for _, ev in ipairs(saida) do
                if ev.n > eco_n and os.clock() - ev.t >= 1.5 then eco_n = ev.n; jogar({ ev.n, ev.w, ev.p, ev.q, ev.pd }) end
            end
            txt = string.format("granadas TESTE: %d jogadas de novo, %d falharam", feitas, falhas)
            return
        end
        eco_ligado = false
        if not (coop_ler_remoto and coop_remoto_seq) then txt = "granadas: posicao.lua antigo"; return end
        if coop_remoto_seq == ultimo_seq_remoto then return end
        ultimo_seq_remoto = coop_remoto_seq
        local r = coop_ler_remoto()
        local lista = r and r.gr
        if type(lista) ~= "table" or #lista == 0 then return end
        -- correcao auditoria: o ultimo item pode nao ser tabela (pacote escrito por outro processo)
        local ultimo = lista[#lista]
        local maior = (type(ultimo) == "table" and tonumber(ultimo[1])) or 0
        -- os numeros comecam pela hora em que o script carregou, entao so voltam se o relogio do parceiro mudou
        if not ultimo_n or maior < ultimo_n then ultimo_n = 0 end
        local jogadas = 0
        for _, ev in ipairs(lista) do
            if type(ev) == "table" and type(ev[1]) == "number" and ev[1] > ultimo_n then
                -- correcao auditoria: no maximo 4 granadas por quadro; as que sobram vao no proximo
                if jogadas >= 4 then break end
                ultimo_n = ev[1]
                if ligado and type(ev[3]) == "table" and type(ev[4]) == "table" then jogar(ev); jogadas = jogadas + 1 end
            end
        end
        txt = string.format("granadas do parceiro: %d jogadas aqui, %d falharam", feitas, falhas)
    end)
    if not ok then txt = "granadas erro: " .. tostring(e) end
end)

re.on_frame(function()
    if not coop_hud_limpo then draw.text(txt, 20, 204, 0xFFFFC070) end
end)

coop_extras = coop_extras or {}
coop_extras.gr = coop_lista_granadas

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    forcar = nil
end
