-- RE4 Coop v51: portas com chave. Quando uma porta trancada destranca no jogo de um (a chave foi usada),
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
-- o nome dela vai para o parceiro, e o jogo dele deixa a mesma porta como "ja aberta" (makeOpened).
-- O jogo nao grava esse "ja aberta" vindo do script, entao a lista fica em coop/portas.json
-- e o script abre de novo quando a porta carregar (por exemplo, depois de carregar o save).
local quadro = 0
local anterior = {}    -- nome -> trancada no ultimo olhar
local minhas = {}      -- portas que destrancaram aqui (vao no pacote)
local abertas = {}     -- nome -> true: portas para manter abertas (minhas e do parceiro)
local ligado = true
local txt = "portas: aguardando"
local log = {}
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 100 then table.remove(log, 1) end; coop_log_gravar("coop/portas_log.json", log) end

pcall(function()
    local s = json.load_file("coop/portas.json")
    if s and s.abertas then for _, n in ipairs(s.abertas) do abertas[n] = true end end
end)
local function salvar()
    local l = {}
    for n in pairs(abertas) do l[#l + 1] = n end
    pcall(function() json.dump_file("coop/portas.json", { abertas = l }) end)
end

function coop_lista_portas() return minhas end
function coop_portas_ligado(v) if v ~= nil then ligado = v end; return ligado end
function coop_portas_limpar() abertas = {}; minhas = {}; salvar(); L("lista limpa") end
function coop_portas_qtd() local n = 0; for _ in pairs(abertas) do n = n + 1 end; return n end

-- v75: comecou um jogo novo: a lista do co-op zera (as portas do jogo anterior nao valem mais).
-- v76: so em jogo NOVO. Carregar um save mantem a lista, para as portas que o parceiro abriu continuarem abertas.
local zerar_pedido = false
local ignoradas = {}
for _, m in ipairs({ "startCampaign", "beginNewGameSection" }) do
    pcall(function()
        local t = sdk.find_type_definition("chainsaw.CampaignManager")
        for _, mm in ipairs(t:get_methods()) do
            if mm:get_name() == m then
                sdk.hook(mm, function(args) zerar_pedido = true end, function(r) return r end)
            end
        end
    end)
end
re.on_frame(function()
    if not zerar_pedido then return end
    zerar_pedido = false
    -- o jogo tambem passa por startCampaign ao continuar um save: so zera se o proprio jogo disser que e jogo novo
    local novo = false
    pcall(function() novo = sdk.get_managed_singleton("chainsaw.CampaignManager"):call("get_IsNewGame") == true end)
    if not novo then L("save carregado: lista de portas mantida"); return end
    abertas, minhas, anterior = {}, {}, {}
    -- as portas que o parceiro ja tinha mandado antes do save ficam de fora (so as que ele destrancar depois entram)
    ignoradas = {}
    pcall(function()
        local r = coop_ler_remoto and coop_ler_remoto()
        for _, n in ipairs(r and r.pt or {}) do if type(n) == "string" then ignoradas[n] = true end end
    end)
    salvar()
    L("jogo novo: lista de portas zerada")
end)

re.on_frame(function()
    quadro = quadro + 1
    if (quadro + 30) % 60 ~= 0 then return end -- v53: desencontrado das outras tarefas periodicas
    local ok, e = pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        if not (cm and cm:call("getPlayerContextRef")) then anterior = {}; return end
        -- o que o parceiro destrancou
        local r = coop_ler_remoto and coop_ler_remoto() or json.load_file("coop/remote.json")
        -- correcao auditoria: lista validada (tabela, nome texto de ate 128 letras), no maximo 512 entradas
        -- lidas e 200 portas novas por tick; o salvar() sai do laco e roda uma vez so, se algo foi adicionado
        if ligado and r and type(r.pt) == "table" then
            local novas, n_pt = 0, math.min(#r.pt, 512)
            for i = 1, n_pt do
                local n = r.pt[i]
                if novas < 200 and type(n) == "string" and #n <= 128 and not abertas[n] and not ignoradas[n] then
                    abertas[n] = true; novas = novas + 1
                    L("parceiro destrancou " .. n)
                end
            end
            if novas > 0 then salvar() end
        end
        local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene()")
        local comps = scene:call("findComponents(System.Type)", sdk.typeof("chainsaw.GmDoor"))
        local vistas, trancadas = 0, 0
        for _, d in ipairs(comps and comps:get_elements() or {}) do
            local go = d:call("get_GameObject")
            -- nome da porta: o nome do objeto tem letras estranhas, entao fica so letras e numeros,
            -- mais a posicao (varias portas tem o mesmo comeco de nome)
            local nome = nil
            pcall(function()
                local p = go:call("get_Transform"):call("get_Position")
                nome = (go:call("get_Name"):gsub("[^%w_]", "")) .. string.format("@%d,%d,%d", math.floor(p.x + 0.5), math.floor(p.y + 0.5), math.floor(p.z + 0.5))
            end)
            local tr = d:get_field("_WasLocked")
            if nome and tr ~= nil then
                vistas = vistas + 1
                if tr then trancadas = trancadas + 1 end
                -- destrancou aqui agora (voce usou a chave): avisa o parceiro
                if anterior[nome] == true and tr == false and not abertas[nome] then
                    abertas[nome] = true; salvar()
                    minhas[#minhas + 1] = nome
                    if #minhas > 30 then table.remove(minhas, 1) end
                    L("voce destrancou " .. nome)
                end
                -- trancada aqui, mas destrancada pelo parceiro (ou antes de carregar o save): abre
                if tr == true and abertas[nome] and ligado then
                    -- a chave "usada" na porta, a porta "ja aberta" e a anotacao de trancada desligada:
                    -- so o makeOpened deixava ela trancar de novo depois que voce passava
                    pcall(function() d:call("onUnlockUseKey(chainsaw.GmGateBase.DoorSide)", 0) end)
                    local okm, em = pcall(function() return d:call("makeOpened()") end)
                    pcall(function() d:set_field("_WasLocked", false) end)
                    L("abrindo " .. nome .. ": " .. (okm and "ok" or ("erro " .. tostring(em))))
                    tr = false
                end
                anterior[nome] = tr
            end
        end
        txt = string.format("portas: %d vistas, %d trancadas, %d abertas pelo co-op", vistas, trancadas, coop_portas_qtd())
    end)
    if not ok then txt = "portas erro: " .. tostring(e) end
end)

re.on_frame(function()
    if not coop_hud_limpo then draw.text(txt, 20, 168, 0xFFE8A86A) end
end)
