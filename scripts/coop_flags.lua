-- Passo 9: sincroniza as marcas da historia que liberam inimigos.
-- So mexe nas marcas que algum nascedouro de inimigo usa, e so liga (nunca desliga).
-- Se uma marca esta ligada no jogo do parceiro e desligada no seu, liga no seu.
local function L(m) log.info("[coop_flags] " .. m) end
local frame, txt = 0, "marcas: aguardando"
local guids = {}        -- texto do guid -> objeto Guid
local ligadas = {}      -- lista de textos ligados aqui (enviada ao parceiro)
local pedidas = {}      -- texto -> frame em que pedi para ligar
local flag_ids = {}     -- texto -> inimigos que dependem dela

local function coletar()
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()")
    local comps = scene:call("findComponents(System.Type)", sdk.typeof("chainsaw.SpawnController"))
    for _, ctl in ipairs(comps and comps:get_elements() or {}) do
        pcall(function()
            local cond = ctl:call("get_SpawnCondition")
            if not cond then return end
            local arr = cond:get_field("_CheckFlags")
            -- quais inimigos este nascedouro solta (para so ligar marca de inimigo que falta)
            local ids = {}
            pcall(function()
                local alvos = ctl:call("get_SpawnTargets")
                for _, p in ipairs(alvos and alvos:get_elements() or {}) do
                    local okid, s = pcall(function() return p:call("get_ContextID"):call("ToString()") end)
                    if okid and s then ids[#ids + 1] = s end
                end
            end)
            for _, it in ipairs(arr and arr:get_elements() or {}) do
                local g = it:get_field("_CheckFlag")
                local s = g and g:call("ToString()")
                if s and not guids[s] then guids[s] = g end
                if s then
                    flag_ids[s] = flag_ids[s] or {}
                    for _, i in ipairs(ids) do flag_ids[s][i] = true end
                end
            end
        end)
    end
end

function coop_lista_flags() return ligadas end

-- Jogo "estavel": seu Leon existe, nao pulou de lugar (carregamento/cena) nos ultimos 10 s,
-- nenhuma cena (cutscene) rodando, e o parceiro esta a menos de `dist` metros.
local estavel_desde, ultima_pos = nil, nil
local function em_cena()
    local ok, v = pcall(function()
        local m = sdk.get_managed_singleton("chainsaw.TimelineEventManager")
        if m then
            for _, g in ipairs({ "get_IsPlaying", "get_IsPlayingEvent", "isPlaying" }) do
                local ok2, x = pcall(function() return m:call(g) end)
                if ok2 and x == true then return true end
            end
        end
        return false
    end)
    return ok and v
end
re.on_frame(function()
    local ok = pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local ctx = cm and cm:call("getPlayerContextRef")
        local p = ctx and ctx:call("get_Position")
        if not p or em_cena() then estavel_desde, ultima_pos = nil, nil; return end
        if ultima_pos and ((p.x - ultima_pos.x) ^ 2 + (p.z - ultima_pos.z) ^ 2) > 25 then estavel_desde = nil end
        ultima_pos = { x = p.x, y = p.y, z = p.z }
        estavel_desde = estavel_desde or os.clock()
    end)
    if not ok then estavel_desde = nil end
end)
function coop_jogo_estavel(r, dist)
    if not estavel_desde or os.clock() - estavel_desde < 10 or not ultima_pos then return false end
    if not r or not r.x then return false end
    local d2 = (r.x - ultima_pos.x) ^ 2 + (r.y - ultima_pos.y) ^ 2 + (r.z - ultima_pos.z) ^ 2
    return d2 < dist * dist
end

local coletado_em = nil
re.on_frame(function()
    frame = frame + 1
    -- v53: desencontrado das outras tarefas periodicas (antes caia no mesmo quadro que portas, itens e menu)
    if (frame + 15) % 60 == 0 then
        local ok, e = pcall(function()
            local mgr = sdk.get_managed_singleton("chainsaw.ScenarioFlagManager")
            if not mgr then return end
            -- v53: procurar os nascedouros na cena toda pesa; antes era a cada segundo, agora a cada 10 s
            if not coletado_em or frame - coletado_em >= 600 then coletar(); coletado_em = frame end
            local novo, total = {}, 0
            local aqui = {}
            for s, g in pairs(guids) do
                total = total + 1
                local okc, v = pcall(function() return mgr:call("checkFlag(System.Guid)", g) end)
                if okc and v then novo[#novo + 1] = s; aqui[s] = true end
            end
            ligadas = novo
            local r = coop_ler_remoto and coop_ler_remoto() or json.load_file("coop/remote.json")
            local pedi = 0
            local pode = coop_jogo_estavel and coop_jogo_estavel(r, 40)
            -- correcao auditoria: lista do parceiro so itera se for tabela, com teto de 1024 marcas
            local fl = (type(r) == "table" and type(r.f) == "table") and r.f or {}
            local n_f = pode and math.min(#fl, 1024) or 0
            for i = 1, n_f do
                local s = fl[i]
                -- so liga a marca se ela solta algum inimigo que existe no parceiro e falta aqui
                local precisa = false
                for i in pairs(flag_ids[s] or {}) do if coop_faltando and coop_faltando[i] then precisa = true end end
                if precisa and guids[s] and not aqui[s] and not pedidas[s] then
                    pedidas[s] = frame
                    pedi = pedi + 1
                    local okr, er = pcall(function() mgr:call("requestSetFlag(System.Guid, System.Boolean)", guids[s], true) end)
                    L("liguei marca " .. s .. " ok=" .. tostring(okr) .. " " .. tostring(er))
                end
            end
            txt = string.format("marcas: %d vistas, %d ligadas aqui, %d ligadas no parceiro, %d pedidas agora", total, #novo, #fl, pedi)
        end)
        if not ok then txt = "marcas erro: " .. tostring(e) end
    end
    if not coop_hud_limpo then draw.text(txt, 20, 140, 0xFFFFCC66) end
end)

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    guids, ligadas, pedidas, flag_ids = {}, {}, {}, {}
    estavel_desde, ultima_pos, coletado_em = nil, nil, nil
end
