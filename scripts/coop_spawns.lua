-- Passo 8 (teste): quando um inimigo aparece no jogo do parceiro e nao no seu,
-- procura o "nascedouro" (spawner) desse inimigo aqui e manda ele nascer tambem.
local frame, txt, pedidos = 0, "spawns: aguardando", {}
local function L(m) log.info("[coop_spawns] " .. m) end

local function id_do_param(p)
    for _, n in ipairs({ "get_ContextID", "get_ID", "get_SpawnerID", "get_SpawnID" }) do
        local ok, v = pcall(function() return p:call(n) end)
        if ok and v then local ok2, s = pcall(function() return v:call("ToString()") end); if ok2 and s then return s, n end end
    end
    for _, f in ipairs({ "_ContextID", "_ID", "_SpawnerID", "<ContextID>k__BackingField", "_SpawnID" }) do
        local ok, v = pcall(function() return p:get_field(f) end)
        if ok and v then local ok2, s = pcall(function() return v:call("ToString()") end); if ok2 and s then return s, f end end
    end
end

local pendentes = {}
local despejou = false
local function despejar(ctl, p)
    if despejou then return end
    despejou = true
    for _, obj in ipairs({ ctl, p }) do
        local td = obj:get_type_definition()
        while td do
            local nomes = {}
            for _, m in ipairs(td:get_methods()) do nomes[#nomes + 1] = m:get_name() end
            L("METODOS " .. td:get_full_name() .. ": " .. table.concat(nomes, ","))
            local campos = {}
            for _, f in ipairs(td:get_fields()) do
                local ok, v = pcall(function() return obj:get_field(f:get_name()) end)
                campos[#campos + 1] = f:get_name() .. "=" .. tostring(ok and v)
            end
            L("CAMPOS " .. td:get_full_name() .. ": " .. table.concat(campos, ","))
            td = td:get_parent_type()
            if td and td:get_full_name():find("^System") then break end
        end
    end
end

local listou_cm = false
local function listar_cm()
    if listou_cm then return end
    listou_cm = true
    for _, nome in ipairs({ "chainsaw.CharacterManager", "chainsaw.EnemyManager", "chainsaw.GameStatsManager", "chainsaw.SpawnManager" }) do
        pcall(function()
            local td = sdk.find_type_definition(nome)
            if not td then L("TIPO " .. nome .. " nao existe"); return end
            local m = {}
            for _, x in ipairs(td:get_methods()) do
                local n = x:get_name()
                if n:find("Dead") or n:find("Kill") or n:find("Save") or n:find("Spawn") or n:find("Defeat") or n:find("Revive") or n:find("Alive") then m[#m + 1] = n end
            end
            L("CM " .. nome .. ": " .. table.concat(m, ","))
        end)
    end
end

local function tentar(faltando)
    pcall(listar_cm)
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()")
    local comps = scene:call("findComponents(System.Type)", sdk.typeof("chainsaw.CharacterSpawnController"))
    local achou = 0
    for _, ctl in ipairs(comps and comps:get_elements() or {}) do
        local alvos = ctl:call("get_SpawnTargets")
        for _, p in ipairs(alvos and alvos:get_elements() or {}) do
            local s, como = id_do_param(p)
            -- pede so uma vez cada inimigo (pedir de novo deixava ele preso carregando)
            local ja = false
            pcall(function() ja = p:get_field("RequestedReady") or p:get_field("RequestedSpawn") end)
            if s and faltando[s] and not pedidos[s] and not ja then
                pedidos[s] = frame
                achou = achou + 1
                local function st()
                    local t = {}
                    for _, g in ipairs({ "get_SpawnEnabled", "get_HasSpawnEnabled", "get_RequestCount", "get_ActiveCount", "get_HasAllSpawned" }) do
                        local okg, v = pcall(function() return ctl:call(g) end)
                        t[#t + 1] = g:sub(5) .. "=" .. tostring(okg and v)
                    end
                    return ctl:get_type_definition():get_full_name() .. " " .. table.concat(t, " ")
                end
                L("antes " .. st())
                pcall(function()
                    local nomes = {}
                    local arr = p:call("get_SpawnStatusFlagNames")
                    for _, n in ipairs(arr and arr:get_elements() or {}) do nomes[#nomes + 1] = tostring(n) end
                    local okn, nx = pcall(function() return p:call("isNextSpawn") end)
                    local okc, ck = pcall(function() return p:call("checkStatus") end)
                    local cond = ctl:call("get_SpawnCondition")
                    local cn = ctl:call("get_SpawnConditionDisplayName")
                    local skip = ctl:call("get_SpawnSkipConditionDisplayName")
                    L("STATUS " .. s .. " flag=" .. tostring(p:call("get_StatusFlag")) .. " nomes=" .. table.concat(nomes, "|")
                      .. " isNextSpawn=" .. tostring(okn and nx) .. " checkStatus=" .. tostring(okc and ck)
                      .. " cond=" .. tostring(cond and cond:get_type_definition():get_full_name()) .. " condNome=" .. tostring(cn) .. " skipNome=" .. tostring(skip))
                    if cond then
                        local campos = {}
                        for _, f in ipairs(cond:get_type_definition():get_fields()) do
                            local okf, v = pcall(function() return cond:get_field(f:get_name()) end)
                            campos[#campos + 1] = f:get_name() .. "=" .. tostring(okf and v)
                        end
                        L("COND " .. table.concat(campos, ","))
                        local mc = {}
                        for _, x in ipairs(cond:get_type_definition():get_methods()) do mc[#mc + 1] = x:get_name() end
                        L("COND metodos: " .. table.concat(mc, ","))
                        local okev, ev = pcall(function() return cond:call("evaluate") end)
                        L("COND evaluate=" .. tostring(okev) .. " " .. tostring(ev))
                        local arr2 = cond:get_field("_CheckFlags")
                        for i, it in ipairs(arr2 and arr2:get_elements() or {}) do
                            local td = it:get_type_definition()
                            local cs = {}
                            for _, f in ipairs(td:get_fields()) do
                                local okf, v = pcall(function() return it:get_field(f:get_name()) end)
                                local txt = tostring(okf and v)
                                pcall(function() if type(v) == "userdata" then txt = v:call("ToString()") or txt end end)
                                cs[#cs + 1] = f:get_name() .. "=" .. txt
                            end
                            local mm = {}
                            for _, x in ipairs(td:get_methods()) do mm[#mm + 1] = x:get_name() end
                            L("FLAG" .. i .. " " .. td:get_full_name() .. ": " .. table.concat(cs, ",") .. " | metodos " .. table.concat(mm, ","))
                        end
                    end
                end)
                -- so o pedido simples (o que fez o Salvador nascer certo); o resto quebrava o carregamento
                pcall(function() ctl:call("setSpawnEnabled", true) end)
                local ok, e = pcall(function() ctl:call("permitSpawn", p) end)
                local ok2, e2, ok3, e3 = true, nil, true, nil
                L("pedi spawn de " .. s .. " permit=" .. tostring(ok) .. "/" .. tostring(ok2) .. " " .. tostring(e2) .. " ready=" .. tostring(ok3) .. " " .. tostring(e3)
                  .. " RequestedReady=" .. tostring(p:get_field("RequestedReady")) .. " RequestedSpawn=" .. tostring(p:get_field("RequestedSpawn")))
            end
        end
    end
    return achou
end

re.on_frame(function()
    frame = frame + 1
    -- 1 segundo depois do pedido, manda o nascedouro ativar
    for i = #pendentes, 1, -1 do
        local q = pendentes[i]
        if frame - q.f >= 60 then
            table.remove(pendentes, i)
            local ok, e = pcall(function() q.p:call("activateSpawn") end)
            local ok2, rr = pcall(function() return q.p:get_field("RequestedReady") end)
            local ok3, rs = pcall(function() return q.p:get_field("RequestedSpawn") end)
            L("ativei " .. q.s .. " ok=" .. tostring(ok) .. " " .. tostring(e) .. " RequestedReady=" .. tostring(rr) .. " RequestedSpawn=" .. tostring(rs))
        end
    end
    -- v53: desencontrado das outras tarefas periodicas e usando o pacote ja lido pelo posicao.lua
    if (frame + 45) % 90 ~= 0 then if not coop_hud_limpo then draw.text(txt, 20, 120, 0xFFAAAAFF) end; return end
    local ok, e = pcall(function()
        local r = coop_ler_remoto and coop_ler_remoto() or json.load_file("coop/remote.json")
        if not r or not r.e then return end
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        -- trava de seguranca: so pede spawn com o jogo estavel ha 10 s e o parceiro perto (mesma area)
        if not coop_jogo_estavel or not coop_jogo_estavel(r, 40) then
            txt = "spawns: pausado (carregando, cena ou parceiro longe)"
            coop_faltando = {}
            return
        end
        local lista = cm:call("get_EnemyContextList")
        local tenho = {}
        for i = 0, lista:call("get_Count") - 1 do
            local c = lista:call("get_Item", i)
            local okid, s = pcall(function() return c:call("get_SpawnerID"):call("ToString()") end)
            if okid and s then tenho[s] = true end
        end
        local faltando, n = {}, 0
        for _, it in ipairs(r.e) do
            if it.id and not tenho[it.id] and (it.hp or 0) > 0 then faltando[it.id] = true; n = n + 1 end
        end
        coop_faltando = faltando
        local achou = n > 0 and tentar(faltando) or 0
        txt = string.format("spawns: %d so no parceiro, %d pedidos agora", n, achou)
    end)
    if not ok then txt = "spawns erro: " .. tostring(e) end
    if not coop_hud_limpo then draw.text(txt, 20, 120, 0xFFAAAAFF) end
end)

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    pedidos, pendentes, despejou = {}, {}, false
end
