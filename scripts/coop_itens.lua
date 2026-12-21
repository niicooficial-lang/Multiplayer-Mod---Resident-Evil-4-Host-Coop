-- RE4 Coop: itens de historia. Quando um pega um item do grupo sm7x (chaves, emblemas, tesouros),
-- o script avisa o parceiro, e o jogo dele coloca o mesmo item no inventario dele.
-- Usa a marca "ja pego" do proprio jogo (getItemGetFlag) para saber o que e novo.
local inv_tipos = { ["chainsaw.KeyItemInventoryController"] = "chave", ["chainsaw.TreasureInventoryController"] = "tesouro" }
local quadro, ids, pegos, base_ok = 0, nil, {}, false
local meus_novos = {}      -- itens que eu peguei nesta sessao (vao no pacote)
local recebidos = {}       -- itens que o parceiro pegou e eu ja tratei
local fila = {}            -- itens do parceiro esperando voce clicar "Receber agora"
local log = {}
local ligado = true
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 100 then table.remove(log, 1) end; json.dump_file("coop/itens_log.json", log) end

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
        if r and r.it then
            for _, v in ipairs(r.it) do
                if not recebidos[v] then
                    -- v45: nao entrega na hora (entregar no meio de uma acao, como usar a manivela, crashou o jogo).
                    -- Fica na fila e so entra quando voce clicar "Receber agora" no menu F10.
                    recebidos[v] = true
                    local nome = tostring(v)
                    local chave = false
                    for _, it in ipairs(ids) do if it.v == v then nome, chave = it.nome, true end end
                    -- v50: so chaves (sm74); versoes antigas do parceiro mandavam municao e tesouro tambem
                    if chave then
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

-- aviso discreto quando tem chave do parceiro esperando
re.on_frame(function()
    if #fila > 0 then
        draw.text(coop_idioma == "en" and "Partner's key waiting: F10 > Options > Receive now" or "Chave do parceiro esperando: F10 > Opcoes > Receber agora", 20, 340, 0xFF66CCEE)
    end
end)

