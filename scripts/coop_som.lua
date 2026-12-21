-- RE4 Coop v53: sons do parceiro. Cada som que o jogo toca no seu Leon (passos, voz, roupa) ou nas suas armas
-- (tiro, recarga, arremesso) vira um numero (o id do som) que vai no pacote. No outro PC o mesmo som toca no
-- corpo do "Player 2", entao voce ouve o parceiro andando, atirando e recarregando no lugar onde ele esta.
local SIG_CRIAR = "createRequestInfo(soundlib.SoundTriggerInfo, via.GameObject, via.GameObject, System.UInt32, System.Boolean, System.Boolean, System.UInt32, via.simplewwise.CallbackType, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>)"
local SIG_TOCAR = "trigger(soundlib.SoundManager.RequestInfo)"
local ligado = true
local seq, saida = os.time() * 100, {}   -- sons que vao no pacote: { n, k, s, j, t }; comeca pela hora (nunca repete numero)
local pedidos = {}                 -- pedido de som -> dados, ate ele tocar
local tocando = false              -- true enquanto este script toca um som do parceiro (para nao mandar de volta)
local meu_corpo = nil
local dono_cache = {}              -- endereco do objeto da arma -> true se a arma e sua
local ultimo_n, ultimo_seq_remoto = nil, -1
local tocados, perdidos = 0, 0
local f4_antes, eco_n, eco_antes = false, 0, false
local txt = "som: aguardando"

local verificar, estat, metodo_vez, quadro, ultimo_resumo = {}, {}, 0, 0, 0
local function conta(m, chave)
    estat[m] = estat[m] or {}
    estat[m][chave] = (estat[m][chave] or 0) + 1
end
local log = {}
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 80 then table.remove(log, 1) end; pcall(json.dump_file, "coop/som_log.json", log) end

function coop_som_ligado(v) if v ~= nil then ligado = v end; return ligado end

local function nome_go(go) local ok, n = pcall(function() return go:call("get_Name") end); return ok and n or "" end

local function arma_minha(go)
    local a = go:get_address()
    local c = dono_cache[a]
    if c ~= nil then return c end
    c = false
    pcall(function()
        for _, tipo in ipairs({ "chainsaw.Gun", "chainsaw.Melee" }) do
            local comp = go:call("getComponent(System.Type)", sdk.typeof(tipo))
            local dono = comp and comp:get_field("<OwnerGameObject>k__BackingField")
            if dono then c = meu_corpo ~= nil and dono:get_address() == meu_corpo; break end
        end
    end)
    dono_cache[a] = c
    return c
end

-- 1) quando o jogo monta um pedido de som num container seu (corpo ou arma), o id do som entra no pacote.
-- v55: o gancho roda em varias linhas do jogo ao mesmo tempo (o som e feito fora do quadro principal),
-- entao ele so compara numeros: o endereco do container contra a lista dos seus, montada no quadro principal.
-- So quando bate e que ele le o id do som. (A versao anterior lia nome e dono de todo som do jogo e derrubava o jogo.)
local meus_conts = {}      -- endereco do container -> "c" (corpo) ou nome da arma; montado no on_frame
local meus_flash = {}      -- endereco do componente do clarao -> nome da arma
local corpo_end = 0
pcall(function()
    local m = sdk.find_type_definition("soundlib.SoundContainer"):get_method(SIG_CRIAR)
    sdk.hook(m, function(args)
        if tocando or not ligado then return end
        local k = meus_conts[sdk.to_int64(args[2])]
        if not k then return end
        if k ~= "c" then
            -- arma: so quando o som e no seu corpo ou sem alvo (o som da granada no chao fica fora)
            local alvo = sdk.to_int64(args[5])
            if alvo ~= 0 and alvo ~= corpo_end then return end
        end
        pcall(function()
            local ti = sdk.to_managed_object(args[3])
            local id = ti and ti:get_field("_TriggerId")
            if not id then return end
            seq = seq + 1
            saida[#saida + 1] = { n = seq, k = k, s = id, j = sdk.to_int64(args[6]) & 0xFFFFFFFF, t = os.clock() }
        end)
    end, function(r) return r end)
end)

-- v55: clarao do tiro. Quando a sua arma desenha o clarao, vai no pacote um evento com s = 0.
local ultimo_elemento = {}   -- nome da arma -> o clarao que ela usou por ultimo
pcall(function()
    local m = sdk.find_type_definition("chainsaw.EPVExpertMuzzleFlashCustom"):get_method("playEffect(chainsaw.EPVExpertMuzzleFlashCustomData.Element)")
    sdk.hook(m, function(args)
        if tocando or not ligado then return end
        local n = meus_flash[sdk.to_int64(args[2])]
        if not n then return end
        pcall(function()
            local el = sdk.to_managed_object(args[3])
            if el and not ultimo_elemento[n] then ultimo_elemento[n] = el:add_ref() end
            seq = seq + 1
            saida[#saida + 1] = { n = seq, k = n, s = 0, j = 0, t = os.clock() }
        end)
    end, function(r) return r end)
end)

-- o que vai no pacote: sons do ultimo segundo (o pacote vai varias vezes, o outro lado ignora repetidos)
function coop_lista_sons()
    local agora, l = os.clock(), {}
    local i = 1
    while saida[i] and (agora - saida[i].t > 1.0 or #saida - i >= 40) do i = i + 1 end
    if i > 1 then
        local nova = {}
        for x = i, #saida do nova[#nova + 1] = saida[x] end
        saida = nova
    end
    for _, e in ipairs(saida) do l[#l + 1] = { e.n, e.k, e.s, e.j } end
    return l
end

-- 3) tocar no Player 2 os sons que o parceiro mandou
local cache_cont = {}   -- chave -> { cont, go, lista = { id -> SoundTriggerInfo } }
local function container_de(go, chave)
    local c = cache_cont[chave]
    if c and c.go_end == go:get_address() then return c end
    c = { go_end = go:get_address(), lista = {} }
    pcall(function()
        for _, comp in ipairs(go:call("get_Components"):get_elements()) do
            local td = comp:get_type_definition()
            local t, voltas = td, 0
            while t and voltas < 8 do
                if t:get_full_name() == "soundlib.SoundContainer" then c.cont = comp; break end
                t = t:get_parent_type(); voltas = voltas + 1
            end
            if c.cont then break end
        end
        if c.cont then
            c.cont = c.cont:add_ref()
            for _, ti in ipairs(c.cont:get_field("_TriggerInfoList"):get_field("_items"):get_elements()) do
                if ti then c.lista[ti:get_field("_TriggerId")] = ti:add_ref() end
            end
        end
    end)
    cache_cont[chave] = c
    return c
end

local function cena() return sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()") end

-- o boneco do parceiro (coop_clone3 monta "coop_parceiro"; a versao com corpo de verdade usa "Player 2")
local parceiro_go, parceiro_procurado_em = nil, -1000
local function achar_parceiro()
    if parceiro_go and os.clock() - parceiro_procurado_em < 2 then return parceiro_go end
    parceiro_procurado_em = os.clock()
    parceiro_go = nil
    pcall(function()
        local c = cena()
        local go = c:call("findGameObject(System.String)", "Player 2") or c:call("findGameObject(System.String)", "coop_parceiro")
        if go then parceiro_go = go:add_ref() end
    end)
    return parceiro_go
end

-- conferencia: um pedido aceito pelo motor de som ganha um PlayingId diferente de 0
local SIG_POS = "trigger(System.UInt32, via.vec3, via.GameObject, System.UInt32, via.simplewwise.CallbackType, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>)"
local function conferir()
    local resta = {}
    for _, v in ipairs(verificar) do
        if quadro - v.f >= 10 then
            pcall(function()
                local pid = v.req:call("get_PlayingId")
                local reg = v.req:call("get_GameObjectRegistered")
                conta(v.m, (pid and pid ~= 0) and "tocando" or "sem_id")
                if reg then conta(v.m, "registrado") end
            end)
        else resta[#resta + 1] = v end
    end
    verificar = resta
    if os.clock() - ultimo_resumo > 30 and next(estat) then
        ultimo_resumo = os.clock()
        local t = {}
        for m, e in pairs(estat) do
            local p = {}
            for k2, n in pairs(e) do p[#p + 1] = k2 .. "=" .. n end
            t[#t + 1] = "metodo " .. m .. ": " .. table.concat(p, " ")
        end
        table.sort(t)
        L("conferencia: " .. table.concat(t, " | "))
    end
end

-- sua arma pelo nome (wp4000...): ha varios objetos com o mesmo nome, so serve o que tem a arma de verdade
local armas_cache, armas_lidas_em = {}, -1000
local function arma_por_nome(nome)
    local go = armas_cache[nome]
    if go and os.clock() - armas_lidas_em < 10 then return go end
    if os.clock() - armas_lidas_em < 1 then return go end
    armas_lidas_em, armas_cache = os.clock(), {}
    pcall(function()
        local eu = sdk.get_managed_singleton("chainsaw.CharacterManager"):call("getPlayerContextRef"):call("get_BodyGameObject"):get_address()
        for _, tipo in ipairs({ "chainsaw.Gun", "chainsaw.Melee" }) do
            local cs = cena():call("findComponents(System.Type)", sdk.typeof(tipo))
            for _, comp in ipairs(cs and cs:get_elements() or {}) do
                pcall(function()
                    local dono = comp:get_field("<OwnerGameObject>k__BackingField")
                    if dono and dono:get_address() == eu then
                        local g = comp:call("get_GameObject")
                        armas_cache[nome_go(g)] = g:add_ref()
                    end
                end)
            end
        end
    end)
    return armas_cache[nome]
end

local function tocar(p2, ev)
    local k, id, junta = ev[2], ev[3], ev[4]
    local c, alvo = nil, p2
    if k == "c" then
        c = container_de(p2, "p2")
        if not (c.cont and c.lista[id]) then
            -- o corpo do Player 2 nao tem esse som: usa o seu corpo, mas com o som no Player 2
            local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
            c = container_de(cm:call("getPlayerContextRef"):call("get_BodyGameObject"), "eu")
        end
    else
        local go = arma_por_nome(k)
        if go then c = container_de(go, k) end
    end
    local ti = c and c.cont and c.lista[id]
    if not ti then
        perdidos = perdidos + 1
        L(string.format("sem som %s %s (container %s)", tostring(k), tostring(id), c and c.cont and "ok" or "nao achado"))
        return
    end
    tocando = true
    metodo_vez = metodo_vez + 1
    -- (os jeitos 2 e 3 do teste anterior derrubaram o motor de som e sairam)
    -- no teste os jeitos 1 e 4 tocaram; fica o 1 (som no boneco do parceiro)
    local metodo = coop_som_metodo or 1
    local ok, err = pcall(function()
        local req = nil
        if metodo == 1 then
            -- 1: origem e alvo no boneco do parceiro
            req = c.cont:call(SIG_CRIAR, ti, p2, alvo, junta or 0, false, false, 0, 0, nil, nil, nil, nil)
        end
        if req then
            pcall(function() req:set_field("<Container>k__BackingField", c.cont) end)
            c.cont:call(SIG_TOCAR, req)
            -- conferencia so quando pedida (segurar os pedidos na memoria pode pesar)
            if coop_som_conferir and #verificar < 50 then verificar[#verificar + 1] = { req = req:add_ref(), m = metodo, f = quadro } end
        end
    end)
    tocando = false
    if not ok then conta(metodo, "erro") end
    if ok then
        tocados = tocados + 1
        if tocados <= 5 then L(string.format("tocou %s %s no %s", tostring(k), tostring(id), nome_go(p2))) end
    else perdidos = perdidos + 1; L("erro ao tocar " .. tostring(k) .. " " .. tostring(id) .. ": " .. tostring(err)) end
end

-- clarao do tiro do parceiro: a sua arma igual desenha o clarao, e o efeito e passado para a arma do boneco
local pendentes_flash, claroes, boneco_sem_arma = {}, 0, {}
local function filhos(tr)
    local r = {}
    local f = tr:call("get_Child")
    while f do r[#r + 1] = f; f = f:call("get_Next") end
    return r
end
local function processar_flash()
    local resta = {}
    for _, p in ipairs(pendentes_flash) do
        pcall(function()
            for _, f in ipairs(filhos(p.tr)) do
                local a = f:get_address()
                if not p.antes[a] then
                    p.antes[a] = true
                    if nome_go(f:call("get_GameObject")):find("^effect_") then
                        local lp, lr = f:call("get_LocalPosition"), f:call("get_LocalRotation")
                        f:call("set_Parent", p.destino)
                        f:call("set_LocalPosition", lp)
                        f:call("set_LocalRotation", lr)
                        claroes = claroes + 1
                        if claroes <= 3 then L("clarao passado para a arma do boneco") end
                    end
                end
            end
        end)
        if quadro < p.ate then resta[#resta + 1] = p end
    end
    pendentes_flash = resta
end
local function clarao(k)
    local arma = arma_por_nome(k)
    if not arma then perdidos = perdidos + 1; return end
    local alvo = cena():call("findGameObject(System.String)", "coop_parceiro_" .. k)
    if not alvo then
        if not boneco_sem_arma[k] then boneco_sem_arma[k] = true; L("boneco sem a arma " .. k .. " na mao, sem clarao") end
        return
    end
    local ok, err = pcall(function()
        local comp = arma:call("getComponent(System.Type)", sdk.typeof("chainsaw.EPVExpertMuzzleFlashCustom"))
        if not comp then return end
        local el = ultimo_elemento[k]
        if not el then el = comp:get_field("_Elements"):call("get_Item", 0) end
        if not el then return end
        local tr = arma:call("get_Transform")
        local antes = {}
        for _, f in ipairs(filhos(tr)) do antes[f:get_address()] = true end
        tocando = true
        comp:call("playEffect(chainsaw.EPVExpertMuzzleFlashCustomData.Element)", el)
        tocando = false
        pendentes_flash[#pendentes_flash + 1] = { tr = tr, antes = antes, destino = alvo:call("get_Transform"), ate = quadro + 3 }
        processar_flash()
    end)
    tocando = false
    if not ok then L("erro no clarao " .. tostring(k) .. ": " .. tostring(err)) end
end
local function evento(p2, ev)
    if ev[3] == 0 then clarao(ev[2]) else tocar(p2, ev) end
end

re.on_frame(function()
    local ok, e = pcall(function()
        if #pendentes_flash > 0 then processar_flash() end
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local ctx = cm and cm:call("getPlayerContextRef")
        local corpo = ctx and ctx:call("get_BodyGameObject")
        if not corpo then meu_corpo = nil; return end
        quadro = quadro + 1
        conferir()
        -- lista dos seus containers de som e dos claroes das suas armas (o gancho so compara enderecos)
        if quadro % 120 == 1 or corpo:get_address() ~= corpo_end then
            pcall(function()
                local novo, flash = {}, {}
                corpo_end = corpo:get_address()
                local cb = container_de(corpo, "eu")
                if cb.cont then novo[cb.cont:get_address()] = "c" end
                armas_lidas_em = -1000
                arma_por_nome("")
                for nome, go in pairs(armas_cache) do
                    local c = container_de(go, nome)
                    if c.cont then novo[c.cont:get_address()] = nome end
                    local fx = go:call("getComponent(System.Type)", sdk.typeof("chainsaw.EPVExpertMuzzleFlashCustom"))
                    if fx then flash[fx:get_address()] = nome end
                end
                meus_conts, meus_flash = novo, flash
            end)
        end
        if corpo:get_address() ~= meu_corpo then meu_corpo = corpo:get_address(); dono_cache = {}; pedidos = {} end
        -- limpa pedidos que nunca tocaram
        local n = 0; for _ in pairs(pedidos) do n = n + 1 end
        if n > 500 then pedidos = {} end

        -- v71: a tecla F4 (teste de eco dos seus sons no boneco do parceiro) foi tirada: quem apertava sem
        -- querer ouvia os proprios sons repetidos. O teste so liga com o boneco de mentira do F9 (coop_teste).
        local eco = coop_eco or coop_parceiro_teste ~= nil
        if eco and not eco_antes then eco_n = seq; L("teste ligado (F9/F4), boneco: " .. (achar_parceiro() and nome_go(achar_parceiro()) or "nenhum")) end
        eco_antes = eco
        coop_eco_ativo = eco
        if eco then
            local p2 = achar_parceiro()
            if p2 then
                for _, ev in ipairs(saida) do
                    if ev.n > eco_n and os.clock() - ev.t >= 0.5 then eco_n = ev.n; evento(p2, { ev.n, ev.k, ev.s, ev.j }) end
                end
            end
            txt = string.format("som TESTE (eco no boneco%s): %d tocados, %d claroes, %d sem som", p2 and "" or " - aperte F9", tocados, claroes, perdidos)
            return
        end
        if not (coop_ler_remoto and coop_remoto_seq) then txt = "som: posicao.lua antigo"; return end
        if coop_remoto_seq == ultimo_seq_remoto then return end
        ultimo_seq_remoto = coop_remoto_seq
        local r = coop_ler_remoto()
        local lista = r and r.sn
        if type(lista) ~= "table" or #lista == 0 then return end
        local maior = lista[#lista][1] or 0
        -- primeiro pacote, ou o parceiro reiniciou o jogo: so marca onde esta, sem tocar o que ja passou
        if not ultimo_n or maior < ultimo_n then ultimo_n = maior; return end
        if not ligado then ultimo_n = maior; return end
        local p2 = achar_parceiro()
        local visivel = false
        if p2 then pcall(function() visivel = p2:call("get_DrawSelf") end) end
        if not visivel then parceiro_go = nil; ultimo_n = maior; return end
        local tocou = 0
        for _, ev in ipairs(lista) do
            if type(ev) == "table" and ev[1] and ev[1] > ultimo_n then
                ultimo_n = ev[1]
                if tocou < 12 then evento(p2, ev); tocou = tocou + 1 end
            end
        end
        txt = string.format("som do parceiro: %d tocados, %d sem som aqui", tocados, perdidos)
    end)
    if not ok then txt = "som erro: " .. tostring(e) end
end)

re.on_frame(function()
    if not coop_hud_limpo then draw.text(txt, 20, 186, 0xFFB0E0FF) end
end)

-- v53: posicao.lua coloca no pacote tudo que estiver em coop_extras
coop_extras = coop_extras or {}
coop_extras.sn = coop_lista_sons
