-- RE4 Coop: itens de historia. Quando um pega um item do grupo sm7x (chaves, emblemas, tesouros),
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
-- o script avisa o parceiro, e o jogo dele coloca o mesmo item no inventario dele.
-- Usa a marca "ja pego" do proprio jogo (getItemGetFlag) para saber o que e novo.
local inv_tipos = { ["chainsaw.KeyItemInventoryController"] = "chave", ["chainsaw.TreasureInventoryController"] = "tesouro" }
local quadro, ids, pegos, base_ok = 0, nil, {}, false
local meus_novos = {}      -- itens que eu peguei nesta sessao (vao no pacote)
local recebidos = {}       -- itens que o parceiro pegou e eu ja tratei
local fila = {}            -- itens do parceiro esperando voce clicar "Receber agora"
local log = {}
local ligado = true
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 100 then table.remove(log, 1) end; coop_log_gravar("coop/itens_log.json", log) end

-- os itens que interessam: grupo sm7x do jogo
local function carregar_ids()
    ids = {}
    local td = sdk.find_type_definition("chainsaw.ItemID")
    for _, f in ipairs(td:get_fields()) do
        local n = f:get_name()
        if n:find("^it_sm74") then ids[#ids + 1] = { nome = n, v = f:get_data(nil) } end
    end
end

local function controles()
    local inv = sdk.get_managed_singleton("chainsaw.InventoryManager")
    local out = {}
    local tabela = inv and inv:get_field("_ControllerTable")
    if not tabela then return out end
    local en = tabela:call("get_Values"):call("GetEnumerator")
    while en:call("MoveNext") do
        local c = en:call("get_Current")
        local t = c and inv_tipos[c:get_type_definition():get_full_name()]
        if t then out[t] = c end
    end
    return out
end

-- v50: o script nao cria o item. Ele acha a mesma chave no mapa daqui, pede para o proprio jogo
-- montar o item a partir dela (generateItemData) e usa o caminho de pegar do jogo (pickupItem).
-- O jeito antigo (criar o item e enfiar no inventario) gravou itens com defeito no save.
-- v60: depois de entregar a chave do parceiro, tira a mesma chave do SEU mapa pelo contador do proprio jogo
-- (addCount, o que zera quando voce mesmo pega). Assim ela some do chao e do mapa e nao da para pegar de novo.
-- Primeiro junta os itens do mapa, depois mexe (mexer no meio da lista pode estragar a leitura dela).
local function limpar_mapa(v, nome)
    local dm = sdk.get_managed_singleton("chainsaw.DropItemManager")
    local col = dm and dm:get_field("_DropItemContext")
    if not col then return 0 end
    local alvos, lugares = {}, 0
    local en = col:call("get_Values"):call("GetEnumerator")
    while en:call("MoveNext") do
        local c = en:call("get_Current")
        local sc = c and c:get_field("_SaveCur")
        local n = (sc and sc:get_field("Count")) or 0
        if sc and sc:get_field("ItemID") == v then
            lugares = lugares + 1
            if n > 0 then alvos[#alvos + 1] = { c = c, n = n } end
        end
    end
    -- v60b: chave que existe em mais de um lugar (ex: chave pequena) e item repetido de verdade:
    -- cada uma e pega separado, entao nao tira nenhuma do mapa
    if lugares > 1 then
        L(string.format("mapa: %s existe em %d lugares, nao tirei", nome, lugares))
        return 0
    end
    local tirados = 0
    for _, a in ipairs(alvos) do
        local ok, e = pcall(function() a.c:call("addCount(System.Int32, System.Boolean)", -a.n, false) end)
        local depois = nil
        pcall(function() depois = a.c:get_field("_SaveCur"):get_field("Count") end)
        L(string.format("mapa: %s qtd %d -> %s (%s)", nome, a.n, tostring(depois), ok and "ok" or tostring(e)))
        if depois == 0 then tirados = tirados + 1 end
    end
    return tirados
end

local function dar_item(v, nome)
    local inv = sdk.get_managed_singleton("chainsaw.InventoryManager")
    if inv:call("getItemGetFlag", v) then
        local t = limpar_mapa(v, nome)
        return t > 0 and "ja tinha, tirei do mapa" or "ja tinha"
    end
    local dm = sdk.get_managed_singleton("chainsaw.DropItemManager")
    local col = dm and dm:get_field("_DropItemContext")
    if not col then return "mapa nao carregado" end
    local en = col:call("get_Values"):call("GetEnumerator")
    local achado
    while en:call("MoveNext") do
        local c = en:call("get_Current")
        local sc = c and c:get_field("_SaveCur")
        if sc and sc:get_field("ItemID") == v and (sc:get_field("Count") or 0) > 0 then achado = c; break end
    end
    if not achado then return "nao achei essa chave no seu mapa" end
    local item = achado:call("generateItemData")
    if not item then return "o jogo nao montou o item" end
    local c = controles()["chave"]
    if not c then return "sem inventario de chaves" end
    local ok = c:call("pickupItem(chainsaw.Item)", item)
    if not ok then return "o jogo recusou" end
    pegos[v] = true
    local t = limpar_mapa(v, nome)
    return t > 0 and "colocado em chave, tirei do mapa" or "colocado em chave"
end

-- posicao.lua chama esta funcao para colocar os itens no pacote
function coop_lista_itens() return meus_novos end
function coop_itens_ligado(v) if v ~= nil then ligado = v end; return ligado end

re.on_frame(function()
    quadro = quadro + 1
    if (quadro + 7) % 30 ~= 0 then return end -- v53: desencontrado das outras tarefas periodicas
    pcall(function()
        local inv = sdk.get_managed_singleton("chainsaw.InventoryManager")
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        if not (inv and cm and cm:call("getPlayerContextRef")) then base_ok = false; return end
        if not ids then carregar_ids() end
        -- 1) o que eu peguei agora
        for _, it in ipairs(ids) do
            local sim = inv:call("getItemGetFlag", it.v) == true
            if sim and not pegos[it.v] then
                pegos[it.v] = true
                if base_ok and not recebidos[it.v] then
                    meus_novos[#meus_novos + 1] = it.v
                    if #meus_novos > 30 then table.remove(meus_novos, 1) end
                    L("eu peguei " .. it.nome)
                end
            end
        end
        if not base_ok then base_ok = true; L("itens: " .. #ids .. " itens de historia vigiados") end
        -- 2) o que o parceiro pegou
        if not ligado then return end
        local r = coop_ler_remoto and coop_ler_remoto() or json.load_file("coop/remote.json")
        if type(r) == "table" and type(r.it) == "table" then
            -- correcao auditoria: no maximo 64 valores por pacote, so numeros; recebidos so anota o que
            -- a gente conhece (valor desconhecido nao enche a tabela: ele e revisto a cada 30 quadros)
            for i = 1, math.min(#r.it, 64) do
                local v = r.it[i]
                if type(v) == "number" and not recebidos[v] then
                    -- v45: nao entrega na hora (entregar no meio de uma acao, como usar a manivela, crashou o jogo).
                    -- Fica na fila e so entra quando voce clicar "Receber agora" no menu F10.
                    local nome = tostring(v)
                    local chave = false
                    for _, it in ipairs(ids) do if it.v == v then nome, chave = it.nome, true end end
                    -- v50: so chaves (sm74); versoes antigas do parceiro mandavam municao e tesouro tambem
                    if chave then
                        recebidos[v] = true
                        fila[#fila + 1] = { v = v, nome = nome }
                        L("parceiro pegou " .. nome .. ": na fila")
                    end
                end
            end
        end
    end)
end)

-- o menu F10 mostra quantos estao na fila e chama esta funcao no botao "Receber agora"
-- v50: entrega de volta, so de chaves (sm74), pelo caminho de pegar do jogo. Continua pela fila:
-- entra quando voce clica "Receber agora" no F10, com o Leon parado.
function coop_itens_fila() return #fila end
coop_itens_ultimo = nil
function coop_itens_receber()
    local entregues = 0
    local resto = {}
    for _, f in ipairs(fila) do
        local ok, res = pcall(dar_item, f.v, f.nome)
        local r = ok and res or ("erro " .. tostring(res))
        L("entregando " .. f.nome .. ": " .. r)
        if ok and (tostring(res):find("^colocado em chave") or tostring(res):find("^ja tinha")) then
            entregues = entregues + 1
        else
            resto[#resto + 1] = f
            coop_itens_ultimo = r
        end
    end
    fila = resto
    return entregues
end

-- v75: recebe sozinho. A chave entra quando o Leon esta parado de verdade ha 1 s (o jogo diz "parado", no chao,
-- sem cena, porta, escada, manivela, mira ou dano). Era isso que o "Receber agora" pedia; entregar no meio de
-- uma acao (manivela) ja derrubou o jogo, por isso as condicoes.
coop_itens_auto = true
pcall(function() local c = json.load_file("coop/itens_opcoes.json"); if c and c.auto ~= nil then coop_itens_auto = c.auto == true end end)
function coop_itens_auto_ligar(v) coop_itens_auto = v; pcall(json.dump_file, "coop/itens_opcoes.json", { auto = v }) end
local parado_desde, quadro_auto, prox_auto = nil, 0, 0
local function leon_parado(ctx)
    local function q(m) local ok, v = pcall(function() return ctx:call(m) end); return ok and v end
    if q("get_IsIdle") ~= true or q("get_IsGround") ~= true then return false end
    for _, m in ipairs({ "get_IsEventLocked", "get_IsTerrainAction", "get_IsMoveGimmickRide", "get_IsDoorPass", "get_IsDamaging",
        "get_IsHolding", "get_IsAiming", "get_IsLadder", "get_IsBoat", "get_IsWeaponChanging", "get_IsReloading", "get_IsTalkActing" }) do
        if q(m) == true then return false end
    end
    return true
end
re.on_frame(function()
    quadro_auto = quadro_auto + 1
    if not coop_itens_auto or #fila == 0 or quadro_auto % 10 ~= 3 then return end
    pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local ctx = cm and cm:call("getPlayerContextRef")
        if not ctx or not leon_parado(ctx) then parado_desde = nil; return end
        parado_desde = parado_desde or os.clock()
        if os.clock() - parado_desde < 1.0 then return end
        parado_desde = nil
        if os.clock() < (prox_auto or 0) then return end
        local n = coop_itens_receber()
        if n > 0 then L("recebido sozinho: " .. n) end
        -- sobrou chave que nao deu (ex.: ainda nao esta no seu mapa): tenta de novo so daqui a 15 s
        if #fila > 0 then prox_auto = os.clock() + 15 end
    end)
end)

-- aviso discreto quando tem chave do parceiro esperando
re.on_frame(function()
    if #fila > 0 and not coop_itens_auto then
        draw.text(coop_idioma == "en" and "Partner's key waiting: F10 > Options > Receive now" or "Chave do parceiro esperando: F10 > Opcoes > Receber agora", 20, 340, 0xFF66CCEE)
    end
end)

