-- Passo 3 do mod co-op: mostra um marcador do parceiro no mundo do jogo
-- Arquivos em reframework\data\coop\ (local.json = voce, remote.json = parceiro)
local status = "procurando jogador..."
local parceiro_txt = "parceiro: sem dados"
local alvo = nil      -- ultima posicao recebida
local suave = nil     -- posicao suavizada que desenhamos
local frame = 0
-- v70: metodos da junta e do tipo Mesh guardados uma vez so
local J_getRot, J_getPos, juntas_ok = nil, nil, nil
pcall(function()
    local tj = sdk.find_type_definition("via.Joint")
    J_getRot, J_getPos = tj:get_method("get_LocalRotation"), tj:get_method("get_LocalPosition")
end)
if not (J_getRot and J_getPos) then J_getRot, J_getPos = nil, nil end
local TIPO_MESH = sdk.typeof("via.render.Mesh")
local function r3(v) return math.floor(v * 1000 + 0.5) / 1000 end
local function ler_juntas(elems, rapido)
    local jr, jp, n, m = {}, {}, 0, 0
    for _, j in ipairs(elems) do
        local a, b
        if rapido then a, b = J_getRot:call(j), J_getPos:call(j)
        else a, b = j:call("get_LocalRotation"), j:call("get_LocalPosition") end
        jr[n + 1], jr[n + 2], jr[n + 3], jr[n + 4] = r3(a.x), r3(a.y), r3(a.z), r3(a.w); n = n + 4
        jp[m + 1], jp[m + 2], jp[m + 3] = r3(b.x), r3(b.y), r3(b.z); m = m + 3
    end
    return jr, jp
end

-- v53: leitura unica do remote.json. Antes cada script abria o arquivo sozinho (um deles todo quadro).
-- Agora este script le a cada 2 quadros e os outros pegam o ultimo pacote com coop_ler_remoto().
-- coop_remoto_seq aumenta quando chega um pacote novo do parceiro (o campo t mudou).
coop_remoto, coop_remoto_seq = nil, 0
local remoto_lido_em, remoto_t = nil, nil
-- v79: o exe (v79+) grava remote_n.json (so um contador) depois de cada pacote novo. Este arquivo pequeno e lido
-- todo quadro e o remote.json (grande, ~7 KB) so quando o contador muda. Antes o remote.json era lido e
-- interpretado todo quadro, mesmo sem pacote novo (uns 0,35 ms por quadro). Com exe antigo (sem contador),
-- ou contador parado por mais de 0,25 s, le o remote.json como antes.
local n_ultimo, n_lido_em, n_falhas, n_desligado_ate = nil, -10, 0, -1
local function contador_mudou()
    local agora = os.clock()
    if agora < n_desligado_ate then return true end
    local c = json.load_file("coop/remote_n.json")
    if not (c and c.n) then
        n_falhas = n_falhas + 1
        if n_falhas >= 5 then n_falhas, n_desligado_ate = 0, agora + 10 end
        return true
    end
    n_falhas = 0
    if c.n ~= n_ultimo or agora - n_lido_em > 0.25 then return true, c.n end
    return false
end
local function ler_arquivo_remoto()
    local mudou, n_novo = contador_mudou()
    if coop_remoto and not mudou then remoto_lido_em = os.clock(); return coop_remoto end
    local r = json.load_file("coop/remote.json")
    remoto_lido_em = os.clock()
    -- arquivo pela metade (o exe estava gravando): fica com o ultimo pacote bom
    if r then
        if n_novo then n_ultimo, n_lido_em = n_novo, os.clock() end -- v79: so marca o contador com o pacote lido inteiro
        coop_remoto = r
        -- v74: coop_remoto_chegou = hora (os.clock) em que o pacote novo chegou; o boneco usa para prever o movimento
        -- correcao auditoria: so avanca a sequencia quando t e numero (t invalido nao conta como pacote novo)
        if type(r.t) == "number" and r.t ~= remoto_t then remoto_t = r.t; coop_remoto_seq = coop_remoto_seq + 1; coop_remoto_chegou = os.clock() end
    end
    return coop_remoto
end
function coop_ler_remoto()
    if not remoto_lido_em or os.clock() - remoto_lido_em > 0.1 then return ler_arquivo_remoto() end
    return coop_remoto
end

-- v80: Reset automatico. Quando o jogo aplica um save carregado (CampaignManager.onApplyLoadedGameSaveData), os
-- scripts do co-op esquecem o que era da partida anterior (inimigos, sons, animais, armadilhas, marcas, boneco),
-- como o "Reset scripts" do REFramework fazia, uns 2 s depois que o Leon aparece. Cada script registra o que zerar
-- em coop_ao_carregar. Opcoes, personagem escolhido, itens a receber e a lista de portas (so zera em jogo novo) ficam.
coop_ao_carregar = coop_ao_carregar or {}
local save_carregado_em, aviso_reset_ate, leon_voltou_em = nil, 0, nil
pcall(function()
    local t = sdk.find_type_definition("chainsaw.CampaignManager")
    for _, mm in ipairs(t:get_methods()) do
        if mm:get_name() == "onApplyLoadedGameSaveData" then
            sdk.hook(mm, function(args) end, function(r) save_carregado_em, leon_voltou_em = os.clock(), nil; return r end)
        end
    end
end)
local function reset_automatico()
    for _, f in ipairs(coop_ao_carregar) do
        -- correcao auditoria: mostra qual script falhou no reset (o pcall so engolia o erro)
        local ok, e = pcall(f)
        if not ok then log.info("[coop] reset falhou: " .. tostring(e)) end
    end
    alvo, suave = nil, nil
    aviso_reset_ate = os.clock() + 4
    pcall(function() log.info("[coop] save carregado: estado do co-op reiniciado (" .. #coop_ao_carregar .. " scripts)") end)
end

local function tentar(obj, nome)
    local ok, r = pcall(function() return obj:call(nome) end)
    if ok then return r end
    return nil
end

local visual = nil
local function caminho(h)
    if not h then return nil end
    local ok, p = pcall(function() return h:call("get_ResourcePath") end)
    if ok and p then return p end
    return nil
end
-- v57: partes ligadas/desligadas de cada malha (ex.: qual mira esta montada na arma).
-- Volta "1101..." so quando alguma parte esta desligada; nil = tudo ligado.
local function bits(m, contar, ler)
    local ok, s = pcall(function()
        local n = m:call(contar) or 0
        if n <= 0 or n > 64 then n = 64 end
        local t, tem0 = {}, false
        for i = 0, n - 1 do
            local v = m:call(ler, i)
            t[#t + 1] = v and "1" or "0"
            if not v then tem0 = true end
        end
        return tem0 and table.concat(t) or nil
    end)
    return ok and s or nil
end
local bits_cache, chamadas_visual = {}, 0
local function ler_peca(f, go, nome, pai)
    local m = go:call("getComponent(System.Type)", TIPO_MESH or sdk.typeof("via.render.Mesh"))
    if not (m and m:call("get_Enabled")) then return nil end
    local mp, mt = caminho(m:call("getMesh")), caminho(m:call("get_Material"))
    if not mp or mp:find("/VFX/") or mp:find("/UI/") then return nil end
    local lp, lr = f:call("get_LocalPosition"), f:call("get_LocalRotation")
    local chave = nome .. "|" .. mp
    local b = bits_cache[chave]
    if not b or chamadas_visual % 3 == 0 then
        b = { pe = bits(m, "getPartsEnableCount", "getPartsEnable"), me = bits(m, "getMaterialsEnableCount", "getMaterialsEnable") }
        bits_cache[chave] = b
    end
    return {
        n = nome, m = mp, mt = mt, pai = pai, pe = b.pe, me = b.me,
        s = f:call("get_SameJointsConstraint") and true or false,
        pj = f:call("get_ParentJoint"),
        lp = { lp.x, lp.y, lp.z }, lr = { lr.x, lr.y, lr.z, lr.w },
    }
end
-- v57: pecas penduradas dentro da arma (ex.: mira laser), ate 2 niveis
local function filhos_arma(tr, pai, lista, nivel)
    local f = tr:call("get_Child")
    while f do
        local go = f:call("get_GameObject")
        if go and go:call("get_DrawSelf") then
            local nome = pai .. "/" .. (go:call("get_Name") or "")
            local p = ler_peca(f, go, nome, pai)
            if p then lista[#lista + 1] = p end
            if nivel < 2 then filhos_arma(f, p and nome or pai, lista, nivel + 1) end
        end
        f = f:call("get_Next")
    end
end
function pecas_visiveis(tr)
    chamadas_visual = chamadas_visual + 1
    local lista = {}
    local f = tr:call("get_Child")
    while f do
        local go = f:call("get_GameObject")
        local nome = go and go:call("get_Name") or ""
        if go and go:call("get_DrawSelf") and not nome:find("^coop") and nome ~= "NewObject" then
            local p = ler_peca(f, go, nome, nil)
            if p then
                lista[#lista + 1] = p
                if nome:find("^wp") then pcall(filhos_arma, f, nome, lista, 1) end
            end
        end
        f = f:call("get_Next")
    end
    return lista
end

re.on_frame(function()
    frame = frame + 1
    local ok, err = pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        if not cm then status = "CharacterManager nao encontrado"; return end
        local ctx = tentar(cm, "getPlayerContextRef")
        local pos = ctx and tentar(ctx, "get_Position")
        if not pos then status = "jogador nao carregado"; leon_voltou_em = nil; return end
        status = string.format("Leon: X %.2f  Y %.2f  Z %.2f", pos.x, pos.y, pos.z)
        -- v80: Leon de volta depois do save carregado: espera 2 s com ele na tela e zera o estado do co-op
        if save_carregado_em then
            leon_voltou_em = leon_voltou_em or os.clock()
            if os.clock() - leon_voltou_em > 2 and os.clock() - save_carregado_em > 2 then
                save_carregado_em, leon_voltou_em = nil, nil
                reset_automatico()
            end
        end

        if frame % 2 == 0 then
            -- passo 5: manda tambem a rotacao do corpo e a pose (juntas do esqueleto)
            local pacote = { x = pos.x, y = pos.y, z = pos.z, t = os.clock() }
            local corpo = tentar(ctx, "get_BodyGameObject")
            local tr = corpo and tentar(corpo, "get_Transform")
            if tr then
                local q = tr:call("get_Rotation")
                pacote.r = { r3(q.x), r3(q.y), r3(q.z), r3(q.w) }
                local js = tr:call("get_Joints")
                if js then
                    local elems = js:get_elements()
                    -- v70: metodos da junta guardados (mais rapido que chamar pelo nome); se falhar uma vez, jeito antigo
                    local okj, jr, jp = false, nil, nil
                    if J_getRot and juntas_ok ~= false then
                        okj, jr, jp = pcall(ler_juntas, elems, true)
                        if not okj then juntas_ok = false end
                    end
                    if not okj then jr, jp = ler_juntas(elems, false) end
                    pacote.jr, pacote.jp = jr, jp
                end
                -- pecas visiveis (roupa, cabelo, cabeca, arma na mao), recalculadas a cada 10 quadros
                -- v79: a lista vai no pacote so quando e recalculada (1 a cada 5 pacotes); o boneco do parceiro
                -- guarda a ultima que recebeu. O pacote fica ~25% menor para gravar, mandar e ler.
                local visual_novo = not visual or frame % 10 == 0
                if visual_novo then visual = pecas_visiveis(tr); pacote.v = visual end
                coop_meu_visual = visual -- v53: o coop_clone3 usa esta lista em vez de percorrer o corpo de novo
            end
            if coop_lista_inimigos then pacote.e = coop_lista_inimigos() end
            if coop_lista_flags then pacote.f = coop_lista_flags() end
            if coop_lista_itens then pacote.it = coop_lista_itens() end
            if coop_lista_portas then pacote.pt = coop_lista_portas() end
            -- v53: campos extras de outros scripts (sn = sons do coop_som, gr = granadas do coop_granadas)
            if coop_extras then for k, f in pairs(coop_extras) do local okx, vx = pcall(f); if okx then pacote[k] = vx end end end
            if coop_meu_nome and #coop_meu_nome > 0 then pacote.nm = coop_meu_nome end
            json.dump_file("coop/local.json", pacote, -1) -- v79: sem recuo (13 KB -> 6 KB; o exe tirava os espacos depois)
        end
        -- v74: le o pacote do parceiro em todo quadro (antes a cada 2): o boneco recebe o movimento ate 1 quadro antes
        do
            local r = ler_arquivo_remoto()
            -- correcao auditoria: so usa posicao nova quando x, y e z sao todos numeros
            if r and type(r.x) == "number" and type(r.y) == "number" and type(r.z) == "number" then alvo = { x = r.x, y = r.y, z = r.z } end
            -- correcao auditoria: pacote novo so com t numerico (t invalido nao renova visto_em)
            if r and type(r.t) == "number" and r.t ~= ultimo_t then ultimo_t, visto_em = r.t, os.clock() end
            if r and type(r.nm) == "string" and #r.nm > 0 then nome_parceiro = string.upper(r.nm:sub(1, 16)) end
        end

        if coop_parceiro_teste then
            alvo, visto_em = coop_parceiro_teste, os.clock()
        end
        if alvo then
            -- suavizacao: anda 20% do caminho ate o alvo a cada quadro
            -- correcao auditoria: se suave ficou com valor invalido (pacote forjado), zera e recomeca do alvo
            if suave and type(suave.x) ~= "number" then suave = nil end
            if not suave then suave = { x = alvo.x, y = alvo.y, z = alvo.z } end
            suave.x = suave.x + (alvo.x - suave.x) * 0.2
            suave.y = suave.y + (alvo.y - suave.y) * 0.2
            suave.z = suave.z + (alvo.z - suave.z) * 0.2

            local dx, dy, dz = suave.x - pos.x, suave.y - pos.y, suave.z - pos.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            -- colisao (opcao do menu F10): se o Leon entrar no parceiro, empurra o Leon de leve para fora
            if coop_colisao and visto_em and os.clock() - visto_em < 1 then
                local hx, hz = pos.x - suave.x, pos.z - suave.z
                local h = math.sqrt(hx * hx + hz * hz)
                if h < 0.6 and h > 0.001 and math.abs(dy) < 1.5 then
                    -- v58: no maximo 5 cm por quadro (antes ate 60 cm de uma vez podia jogar o Leon dentro da mesa ou da parede)
                    local passo = math.min(0.6 - h, 0.05)
                    local corpo = tentar(ctx, "get_BodyGameObject")
                    local tr = corpo and tentar(corpo, "get_Transform")
                    if tr then
                        local p = tr:call("get_Position")
                        tr:call("set_Position", Vector3f.new(p.x + hx / h * passo, p.y, p.z + hz / h * passo))
                    end
                end
            end
            parceiro_dist = (visto_em and os.clock() - visto_em < 3) and dist or nil
            parceiro_txt = string.format("Parceiro: X %.2f  Y %.2f  Z %.2f  (%.1f m)", suave.x, suave.y, suave.z, dist)

            -- v36: nome do parceiro em azul claro, meio transparente, acima da cabeca (some de longe)
            if dist > 1.0 and dist < 60 and visto_em and os.clock() - visto_em < 3 then
                local cabeca = draw.world_to_screen(Vector3f.new(suave.x, suave.y + 2.05, suave.z))
                if cabeca and coop_desenhar_placa then
                    -- v56: placa bonita do coop_placa.lua (se der erro, volta pro nome simples)
                    local okp, errp = pcall(coop_desenhar_placa, cabeca.x, cabeca.y, dist)
                    if not okp then coop_desenhar_placa = nil; json.dump_file("coop/placa_erro.json", { erro = tostring(errp) }) end
                elseif cabeca then
                    local nome = nome_parceiro or "PLAYER 2"
                    if coop_nome_dele and #coop_nome_dele > 0 then nome = string.upper(coop_nome_dele) end
                    draw.text(nome, cabeca.x - #nome * 3.5, cabeca.y, 0xB0FFB060)
                end
            end
        end
    end)
    if not ok then status = "erro: " .. tostring(err) end
    if os.clock() < aviso_reset_ate then
        draw.text(coop_idioma == "en" and "Save loaded: co-op state reset" or "Save carregado: co-op reiniciado", 20, 60, 0xC0FFB060)
    end
    if coop_hud_limpo then
        -- tela limpa: uma linha so, com a distancia do parceiro e o ping
        local linha = parceiro_dist and string.format(coop_idioma == "en" and "Partner: %.1f m" or "Parceiro: %.1f m", parceiro_dist) or (coop_idioma == "en" and "Partner: --" or "Parceiro: --")
        if coop_ping_txt then linha = linha .. "   |   " .. (coop_ping_txt:match("ping: %d+ ms") or coop_ping_txt) end
        draw.text(linha, 20, 20, 0xC0FFB060)
    else
        draw.text(status, 20, 20, 0xFFFFFFFF)
        draw.text(parceiro_txt, 20, 40, 0xFF00FFFF)
    end
end)
