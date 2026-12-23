-- Menu do co-op dentro do jogo (F10 abre e fecha). v49: visual com barra lateral e abas.
-- Hospedar: espera o parceiro entrar. Entrar: digita o IP de quem hospeda.
-- O menu so escreve o pedido em coop/conexao.json; quem conecta e o RE4Coop.exe, que precisa estar aberto.
-- v71: escolha de idioma (portugues ou ingles) na barra lateral. Fica guardada em coop/menu.json (idioma).
-- Quem ja usava o mod continua em portugues; instalacao nova comeca em ingles.
local aberto = false
local antes = false
local ip_digitado = ""
local st, pj = nil, nil
-- correcao auditoria (M3): t do status.json e hora em que ele parou de mudar (stale = exe morto)
local st_t_anterior, st_parado_desde = nil, nil
local menu_aviso, menu_aviso_ate = nil, 0 -- motivo mostrado quando o clique num botao e ignorado
local quadro = 0
local aba = "inicio"
coop_idioma = nil
pcall(function()
    local c = json.load_file("coop/menu.json")
    if c and c.ip then ip_digitado = c.ip end
    if c and c.nome then coop_meu_nome = c.nome end
    if c and c.nome_dele then coop_nome_dele = c.nome_dele end
    if c and c.colisao ~= nil then coop_colisao = c.colisao end
    if c and c.depurar ~= nil then coop_depurar = c.depurar end -- v56: textos de teste
    if c and c.roupa_minha2 ~= nil then coop_roupa_minha = c.roupa_minha2 end -- v57: chave nova, o padrao mudou
    if c then coop_idioma = (c.idioma == "en") and "en" or "pt" end
    if c and c.previsao ~= nil then coop_previsao = c.previsao end -- v74: prever o movimento do parceiro
end)
if coop_idioma == nil then coop_idioma = "en" end
coop_meu_nome = coop_meu_nome or ""
coop_nome_dele = coop_nome_dele or ""
coop_colisao = coop_colisao or false
coop_depurar = coop_depurar or false; coop_hud_limpo = not coop_depurar
if coop_roupa_minha == nil then coop_roupa_minha = false end
local function salvar_menu()
    json.dump_file("coop/menu.json", { ip = ip_digitado, nome = coop_meu_nome, nome_dele = coop_nome_dele,
        colisao = coop_colisao, depurar = coop_depurar, roupa_minha2 = coop_roupa_minha, idioma = coop_idioma, previsao = coop_previsao })
end

-- v71: texto no idioma escolhido (os outros scripts tem a mesma funcao, local)
local function TR(pt, en) if coop_idioma == "en" then return en end return pt end
function coop_tr(pt, en) return TR(pt, en) end

local function pedir(t)
    json.dump_file("coop/conexao.json", t)
end

-- cores no formato do jogo (AABBGGRR)
local AZUL, VERDE, AMARELO, CINZA, BRANCO, VERMELHO = 0xFFE8A86A, 0xFF66DD66, 0xFF66CCEE, 0xFF8C8580, 0xFFEEEEEE, 0xFF5A5AE6
-- tema escuro azulado (indices de cor do imgui: todos do mesmo tipo, entao empilhar e seguro)
local TEMA = {
    { 2, 0xF5181412 },  -- fundo da janela
    { 3, 0xFF201B19 },  -- fundo das areas internas
    { 5, 0xFF3A322E },  -- borda
    { 7, 0xFF2A2421 },  -- caixas de texto
    { 8, 0xFF332C28 },
    { 9, 0xFF3C342F },
    { 10, 0xFF141110 }, -- barra de titulo
    { 11, 0xFF1C1816 },
    { 12, 0xFF141110 },
    { 18, 0xFFE8A86A }, -- marca da caixinha
    { 21, 0xFF2C2522 }, -- botoes
    { 22, 0xFF3A322D },
    { 23, 0xFFB07A4E },
    { 24, 0xFF2C2522 }, -- cabecalhos
    { 25, 0xFF3A322D },
    { 27, 0xFF3A322E }, -- linha separadora
}

-- botao largo de duas linhas, como um cartao
local function cartao(id, t1, t2, largura)
    local ok, r = pcall(imgui.button, t1 .. "\n" .. t2 .. "##" .. id, Vector2f.new(largura or 330, 46))
    return ok and r
end

-- correcao auditoria (M3): o exe reescreve status.json com um t sempre maior; mesmo t por mais de 3 s
-- significa que o programa parou (morreu ou pausou) e o menu nao pode mais dizer "conectado".
-- Com exe antigo (sem o campo t) st_parado_desde nunca enche: a deteccao fica desligada, como antes
local function status_parado()
    return st_parado_desde ~= nil and os.clock() - st_parado_desde > 3
end

-- botao que so funciona com o exe vivo (Hospedar, Entrar, Copiar): com o programa parado o arquivo
-- que o botao grava (conexao.json / copiar.json) nao sera lido, entao o clique so explica o motivo
local function exe_vivo()
    if not status_parado() then return true end
    menu_aviso = TR("Clique ignorado: o RE4Coop parou de responder.", "Click ignored: RE4Coop stopped responding.")
    menu_aviso_ate = os.clock() + 4
    return false
end

local function status_txt()
    if not st then return TR("RE4Coop.exe fechado - abra e deixe aberto", "RE4Coop.exe is closed - open it and keep it running"), AMARELO end
    if status_parado() then
        return TR("RE4Coop parado? Abra o programa de novo.", "RE4Coop stopped? Relaunch the program."), VERMELHO
    end
    local modo = st.modo or "parado"
    local p = pj and tonumber(pj.ping) or -1
    local conectado = p >= 0
    if modo == "hospedar" then
        if conectado then return TR("Hospedando - parceiro conectado (", "Hosting - partner connected (") .. p .. " ms)", VERDE end
        return TR("Hospedando - esperando o parceiro entrar", "Hosting - waiting for your partner to join"), AMARELO
    elseif modo == "entrar" then
        if conectado then return TR("Conectado em ", "Connected to ") .. tostring(st.parceiro) .. " (" .. p .. " ms)", VERDE end
        return TR("Tentando conectar em ", "Connecting to ") .. tostring(st.parceiro) .. "...", AMARELO
    end
    return TR("Desconectado", "Disconnected"), CINZA
end

local function lista_ips()
    local n = 0
    for ip in tostring(st and st.meus_ips or ""):gmatch("[0-9]+%.[0-9]+%.[0-9]+%.[0-9]+") do
        n = n + 1
        local radmin = ip:match("^26%.") ~= nil
        imgui.text_colored("  " .. ip, BRANCO)
        imgui.same_line()
        imgui.text_colored(radmin and TR("(Radmin, use esse)", "(Radmin, use this one)") or TR("(rede de casa)", "(home network)"), radmin and VERDE or CINZA)
        imgui.same_line()
        if imgui.button(TR("Copiar", "Copy") .. "##" .. n) and exe_vivo() then
            json.dump_file("coop/copiar.json", { ip = ip })
            copiado_ip, copiado_ate = ip, os.clock() + 2
        end
    end
    if n == 0 then imgui.text_colored(TR("  nenhum IP encontrado", "  no IP found"), CINZA) end
    if copiado_ate and os.clock() < copiado_ate then imgui.text_colored(TR("Copiado: ", "Copied: ") .. copiado_ip .. TR(" (cole com Ctrl+V)", " (paste with Ctrl+V)"), VERDE) end
end

local function entrar()
    local ip = (ip_digitado or ""):gsub("%s", "")
    if ip:match("^%d+%.%d+%.%d+%.%d+$") then
        pedir({ modo = "entrar", ip = ip })
        ip_digitado = ip
        salvar_menu()
    end
end

local function aba_inicio()
    imgui.text_colored(TR("ACOES RAPIDAS", "QUICK ACTIONS"), CINZA)
    imgui.spacing()
    if cartao("h", TR("Hospedar", "Host"), TR("Espere o parceiro entrar no seu jogo.", "Wait for your partner to join your game.")) and exe_vivo() then pedir({ modo = "hospedar" }) end
    imgui.spacing()
    if cartao("e", TR("Entrar com IP", "Join with IP"), TR("Use o IP que o parceiro passou.", "Use the IP your partner gave you.")) then aba = "conexao" end
    imgui.spacing()
    if cartao("d", TR("Desconectar", "Disconnect"), TR("Sai da sessao com o parceiro.", "Leave the session with your partner.")) then pedir({ modo = "parar" }) end
end

local function aba_conexao()
    imgui.text_colored(TR("SEUS IPS", "YOUR IPS"), CINZA)
    imgui.text_colored(TR("Passe um deles para o parceiro.", "Give one of them to your partner."), CINZA)
    lista_ips()
    imgui.spacing()
    imgui.separator()
    imgui.text_colored(TR("ENTRAR NO JOGO DO PARCEIRO", "JOIN YOUR PARTNER'S GAME"), CINZA)
    local mudou, v = imgui.input_text("IP##ipdele", ip_digitado)
    if mudou then ip_digitado = v end
    if imgui.button(TR("  Entrar  ", "  Join  ") .. "##b_entrar") and exe_vivo() then entrar() end
    imgui.same_line()
    if imgui.button(TR("  Hospedar  ", "  Host  ") .. "##b_hospedar") and exe_vivo() then pedir({ modo = "hospedar" }) end
    imgui.same_line()
    if imgui.button(TR("  Desconectar  ", "  Disconnect  ") .. "##b_parar") and exe_vivo() then pedir({ modo = "parar" }) end
end

local function aba_jogadores()
    imgui.text_colored(TR("NOMES", "NAMES"), CINZA)
    local m3, v3 = imgui.input_text(TR("Seu nome", "Your name") .. "##meunome", coop_meu_nome)
    if m3 then coop_meu_nome = v3:sub(1, 16); salvar_menu() end
    local m4, v4 = imgui.input_text(TR("Nome do parceiro", "Partner's name") .. "##nomedele", coop_nome_dele)
    if m4 then coop_nome_dele = v4:sub(1, 16); salvar_menu() end
    imgui.text_colored(TR("Vazio = aparece o nome que ele escolheu.", "Leave it empty to show the name your partner chose."), CINZA)
    imgui.spacing()
    imgui.separator()
    imgui.text_colored(TR("PARCEIRO", "PARTNER"), CINZA)
    local p = pj and tonumber(pj.ping) or -1
    if p >= 0 then
        imgui.text_colored("Ping: " .. p .. " ms", p < 80 and VERDE or (p < 160 and AMARELO or VERMELHO))
    else
        imgui.text_colored("Ping: --", CINZA)
    end
    local m7, v7 = imgui.checkbox(TR("Mostrar o parceiro com a sua roupa", "Show your partner wearing your outfit") .. "##roupa", coop_roupa_minha)
    if m7 then coop_roupa_minha = v7; salvar_menu() end
    imgui.text_colored(TR("Desligado: ele aparece com a roupa, as armas e as miras dele. Ligue so se ele ficar invisivel.",
        "Off: your partner shows up with their own outfit, weapons and sights. Turn it on only if they turn invisible."), CINZA)
    -- v74: o boneco anda um pouco a frente (pela velocidade do parceiro) para compensar o tempo do pacote
    local mp, vp = imgui.checkbox(TR("Prever o movimento do parceiro (menos atraso)", "Predict your partner's movement (less delay)") .. "##prever", coop_previsao ~= false)
    if mp then coop_previsao = vp; salvar_menu() end
    -- v58: parceiro travado (coop_puxar.lua)
    if coop_puxar_parceiro then
        imgui.spacing()
        imgui.separator()
        imgui.text_colored(TR("PARCEIRO TRAVADO", "PARTNER STUCK"), CINZA)
        if imgui.button(TR("Puxar parceiro (F5)", "Pull partner (F5)") .. "##puxar") then coop_puxar_parceiro() end
        imgui.same_line()
        if imgui.button(TR("Ir ate o parceiro", "Go to partner") .. "##irate") then coop_ir_ate_parceiro() end
        imgui.text_colored(TR("Puxar traz o Leon dele para perto de voce. Os dois na v58.",
            "Pull brings your partner's Leon next to you. Both players need v58 or newer."), CINZA)
    end
    -- troca de personagem (coop_troca.lua)
    if coop_troca_menu then
        imgui.spacing()
        imgui.separator()
        pcall(coop_troca_menu)
    end
end

-- v71: motivo de uma chave que nao entrou (o coop_itens.lua devolve em portugues)
local MOTIVOS_EN = {
    ["ja tinha, tirei do mapa"] = "already had it, removed it from the map",
    ["ja tinha"] = "already had it",
    ["mapa nao carregado"] = "map not loaded",
    ["nao achei essa chave no seu mapa"] = "this key isn't on your map",
    ["o jogo nao montou o item"] = "the game didn't create the item",
    ["sem inventario de chaves"] = "no key inventory",
    ["o jogo recusou"] = "the game refused it",
}
local function motivo(m)
    if coop_idioma ~= "en" then return m end
    m = tostring(m)
    if MOTIVOS_EN[m] then return MOTIVOS_EN[m] end
    if m:find("^erro ") then return "error " .. m:sub(6) end
    return m
end

local function aba_opcoes()
    imgui.text_colored(TR("JOGO", "GAME"), CINZA)
    local m5, v5 = imgui.checkbox(TR("Colisao entre os players", "Collision between players") .. "##colisao", coop_colisao)
    if m5 then coop_colisao = v5; salvar_menu() end
    local m6, v6 = imgui.checkbox(TR("Mostrar textos de teste (para achar erros)", "Show debug text (to find bugs)") .. "##depurar", coop_depurar == true)
    if m6 then coop_depurar = v6; coop_hud_limpo = not v6; salvar_menu() end
    imgui.spacing()
    imgui.text_colored(TR("CHEFES", "BOSSES"), CINZA)
    local m9, v9 = imgui.checkbox(TR("Modo chefe (ligue na luta de chefe)", "Boss mode (turn it on for boss fights)") .. "##chefe", coop_modo_chefe == true)
    if m9 then coop_modo_chefe = v9 end
    imgui.text_colored(TR("So divide a vida dos inimigos com 5000+ de vida.", "Only shares health for enemies with 5000+ HP."), CINZA)
    imgui.text_colored(TR("Desligue depois da luta (Dr. Salvador, Garrador...).", "Turn it off after the fight (Dr. Salvador, Garrador...)."), CINZA)
    imgui.spacing()
    imgui.text_colored(TR("CHAVES DO PARCEIRO", "PARTNER'S KEYS"), CINZA)
    if coop_itens_ligado then
        local m2, v2 = imgui.checkbox(TR("Receber as chaves que o parceiro pegar", "Receive the keys your partner picks up") .. "##chaves", coop_itens_ligado())
        if m2 then coop_itens_ligado(v2) end
    end
    -- v75: receber sozinho quando o Leon fica parado
    if coop_itens_auto_ligar then
        local ma, va = imgui.checkbox(TR("Receber sozinho (quando o Leon fica parado 1 s)", "Receive automatically (when Leon stands still for 1 s)") .. "##chaves_auto", coop_itens_auto == true)
        if ma then coop_itens_auto_ligar(va) end
    end
    if coop_itens_fila then
        local nf = coop_itens_fila()
        if nf > 0 then
            imgui.text_colored(nf .. TR(" chave(s) esperando", " key(s) waiting"), AMARELO)
            imgui.same_line()
            if imgui.button(TR("Receber agora", "Receive now") .. "##receber") then
                itens_msg = TR("Recebidas: ", "Received: ") .. tostring(coop_itens_receber())
                if coop_itens_ultimo then itens_msg = itens_msg .. " (" .. motivo(coop_itens_ultimo) .. ")" end
            end
            imgui.text_colored(TR("Clique com o Leon parado, fora de porta ou cutscene.", "Click while Leon is standing still, away from doors and cutscenes."), CINZA)
        else
            imgui.text_colored(TR("Nenhuma chave esperando.", "No keys waiting."), CINZA)
        end
        if itens_msg then imgui.text_colored(itens_msg, VERDE) end
    end
    imgui.spacing()
    imgui.text_colored(TR("PORTAS COM CHAVE", "LOCKED DOORS"), CINZA)
    if coop_portas_ligado then
        local m8, v8 = imgui.checkbox(TR("Abrir as portas que o parceiro destrancar", "Open the doors your partner unlocks") .. "##portas", coop_portas_ligado())
        if m8 then coop_portas_ligado(v8) end
        imgui.text_colored(coop_portas_qtd() .. TR(" porta(s) na lista do co-op", " door(s) on the co-op list"), CINZA)
        if imgui.button(TR("Limpar lista (jogo novo)", "Clear list (new game)") .. "##limpar") then coop_portas_limpar() end
        imgui.text_colored(TR("A lista tambem zera sozinha quando voce comeca um jogo novo.",
            "The list also clears by itself when you start a new game."), CINZA)
    end
    imgui.spacing()
    imgui.separator()
    imgui.text_colored(TR("Opcoes dos inimigos: Insert > RE4 Coop - inimigos", "Enemy options: Insert > RE4 Coop - Enemies"), CINZA)
end

local function aba_ajuda()
    imgui.text_colored(TR("COMO JOGAR", "HOW TO PLAY"), CINZA)
    imgui.text(TR("1. Os dois abrem o RE4Coop.exe e deixam aberto.", "1. Both players open RE4Coop.exe and keep it running."))
    imgui.text(TR("2. Usem o mesmo capitulo e a mesma parte da fase.", "2. Be at the same chapter and the same part of the level."))
    imgui.text(TR("3. Um clica em Hospedar e passa o IP (aba Conexao).", "3. One player clicks Host and shares their IP (Connection tab)."))
    imgui.text(TR("4. O outro cola o IP em Conexao e clica em Entrar.", "4. The other pastes the IP in Connection and clicks Join."))
    imgui.text(TR("5. Verde no topo = conectado.", "5. Green at the top = connected."))
    imgui.spacing()
    imgui.text_colored(TR("Com Radmin VPN, use o IP que comeca com 26.", "With Radmin VPN, use the IP that starts with 26."), CINZA)
end

local ABAS = {
    { "inicio", "Inicio", "Home", aba_inicio },
    { "conexao", "Conexao", "Connection", aba_conexao },
    { "jogadores", "Jogadores", "Players", aba_jogadores },
    { "opcoes", "Opcoes", "Options", aba_opcoes },
    { "ajuda", "Como usar", "How to use", aba_ajuda },
}

-- uma area interna: so chama o fim se o comeco deu certo, e o conteudo nunca impede o fim
local function area(id, w, h, corpo)
    local ok = pcall(imgui.begin_child_window, id, Vector2f.new(w, h), true, 0)
    if not ok then pcall(corpo); return end
    pcall(corpo)
    imgui.end_child_window()
end

-- botao que fica destacado quando esta escolhido
local function botao_marcado(rotulo, marcado, w, h)
    local empilhou = marcado and pcall(imgui.push_style_color, 21, 0xFFB07A4E)
    local ok, r = pcall(imgui.button, rotulo, Vector2f.new(w, h))
    if empilhou then imgui.pop_style_color(1) end
    return ok and r
end

local function lateral()
    imgui.text_colored("RESIDENT EVIL 4", AZUL)
    imgui.text_colored("CO-OP", AZUL)
    imgui.spacing()
    for _, a in ipairs(ABAS) do
        if botao_marcado(TR(a[2], a[3]) .. "##aba_" .. a[1], aba == a[1], 120, 30) then aba = a[1] end
    end
    imgui.spacing()
    imgui.separator()
    local nome = coop_meu_nome ~= "" and coop_meu_nome or TR("Sem nome", "No name")
    imgui.text_colored(nome, BRANCO)
    imgui.text_colored(TR("F10 fecha", "F10 closes"), CINZA)
    -- v71: idioma do menu
    imgui.spacing()
    imgui.separator()
    imgui.text_colored("Idioma / Language", CINZA)
    if botao_marcado("PT-BR##idioma_pt", coop_idioma ~= "en", 58, 24) and coop_idioma ~= "pt" then coop_idioma = "pt"; salvar_menu() end
    imgui.same_line()
    if botao_marcado("EN##idioma_en", coop_idioma == "en", 58, 24) and coop_idioma ~= "en" then coop_idioma = "en"; salvar_menu() end
end

local function conteudo()
    area("lateral", 140, 400, lateral)
    imgui.same_line()
    area("principal", 360, 400, function()
        local t, cor = status_txt()
        imgui.text_colored("STATUS", CINZA)
        imgui.same_line()
        imgui.text_colored(t, cor)
        if menu_aviso and os.clock() < menu_aviso_ate then imgui.text_colored(menu_aviso, VERMELHO) end
        imgui.separator()
        imgui.spacing()
        for _, a in ipairs(ABAS) do if a[1] == aba then a[4]() end end
    end)
end

re.on_frame(function()
    quadro = quadro + 1
    local agora = reframework:is_key_down(0x79) -- F10
    if agora and not antes then aberto = not aberto end
    antes = agora
    if (quadro + 22) % 30 == 0 then -- v53: desencontrado das outras tarefas periodicas
        -- correcao auditoria: o RE4Coop.exe grava esses arquivos enquanto o jogo le; arquivo meio
        -- escrito nao pode derrubar o quadro, e em falha fica o valor que ja estava
        local ok1, st2 = pcall(json.load_file, "coop/status.json")
        if ok1 and type(st2) == "table" then st = st2 end
        local ok2, pj2 = pcall(json.load_file, "coop/ping.json")
        if ok2 and type(pj2) == "table" then pj = pj2 end
        -- correcao auditoria (M3): o exe reescreve status.json a cada 500 ms com t sempre novo;
        -- t igual ao anterior congela o relogio (parado_desde), t mudando zera. Sem campo t (exe
        -- antigo) os dois ficam nil e nada muda em relacao ao comportamento de antes
        local t_agora = st and st.t
        if type(t_agora) == "number" then
            if t_agora ~= st_t_anterior then
                st_t_anterior, st_parado_desde = t_agora, nil
            elseif st_parado_desde == nil then
                st_parado_desde = os.clock()
            end
        else
            st_t_anterior, st_parado_desde = nil, nil
        end
    end
    if not aberto then return end

    -- as cores entram antes da janela e saem depois dela, sempre na mesma quantidade
    local empilhadas = 0
    for _, c in ipairs(TEMA) do
        if pcall(imgui.push_style_color, c[1], c[2]) then empilhadas = empilhadas + 1 end
    end
    imgui.set_next_window_size(Vector2f.new(530, 450), 4) -- 4 = so na primeira vez
    if imgui.begin_window("Resident Evil 4 Co-op", true, 0) == false then aberto = false end
    pcall(conteudo)
    imgui.end_window()
    if empilhadas > 0 then imgui.pop_style_color(empilhadas) end
end)
