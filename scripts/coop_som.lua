-- v74: arma que voce nao tem (DLC ou outra) tambem toca som; vozes do Leon caladas/trocadas nos outros personagens.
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
-- RE4 Coop v53: sons do parceiro. Cada som que o jogo toca no seu Leon (passos, voz, roupa) ou nas suas armas
-- (tiro, recarga, arremesso) vira um numero (o id do som) que vai no pacote. No outro PC o mesmo som toca no
-- corpo do "Player 2", entao voce ouve o parceiro andando, atirando e recarregando no lugar onde ele esta.
local SIG_CRIAR = "createRequestInfo(soundlib.SoundTriggerInfo, via.GameObject, via.GameObject, System.UInt32, System.Boolean, System.Boolean, System.UInt32, via.simplewwise.CallbackType, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>, System.Action`1<soundlib.SoundManager.RequestInfo>)"
local SIG_TOCAR = "trigger(soundlib.SoundManager.RequestInfo)"
local ligado = true
local seq, saida = os.time() * 100, {}   -- sons que vao no pacote: { n, k, s, j, t }; comeca pela hora (nunca repete numero)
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
local function L(t) log[#log + 1] = os.date("%H:%M:%S ") .. t; if #log > 80 then table.remove(log, 1) end; coop_log_gravar("coop/som_log.json", log) end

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
-- v74: vozes. cabeca_hash = junta "Head" (as vozes do Leon saem dela). eu_trocado = voce esta com outro personagem.
local cabeca_hash, eu_trocado, fila_gemidos = 0, false, {}
local calar_leon, voz_personagem = true, true
pcall(function()
    local c = json.load_file("coop/vozes.json")
    if type(c) == "table" then
        if c.calar ~= nil then calar_leon = c.calar == true end
        if c.personagem ~= nil then voz_personagem = c.personagem == true end
    end
end)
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
            -- v74: vai junto o evento do som (e) e se e voz (v: 1 gemido, 2 fala). A voz do Leon fica na cabeca e toca 1 por vez.
            local e = ti:get_field("_EventId") or 0
            local v = 0
            -- so marca quando voce esta com outro personagem: o parceiro cala essa voz do Leon ou troca pelo gemido do personagem
            if k == "c" and eu_trocado and cabeca_hash ~= 0 and ti:get_field("_OffsetJointHash") == cabeca_hash and ti:get_field("_Limit") == 1 then
                v = (ti:get_field("_Priority") == 1) and 1 or 2
                if v == 1 and voz_personagem then fila_gemidos[#fila_gemidos + 1] = id end
            end
            seq = seq + 1
            saida[#saida + 1] = { n = seq, k = k, s = id, j = sdk.to_int64(args[6]) & 0xFFFFFFFF, t = os.clock(), e = e, v = v }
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
    for _, e in ipairs(saida) do l[#l + 1] = { e.n, e.k, e.s, e.j, e.e or 0, e.v or 0 } end
    return l
end
-- v75: arquivo de som de cada arma que tocou no ultimo segundo (ex.: wp4201 -> snd_cont_wp_4201.user).
-- O outro PC carrega esse arquivo e toca o som EXATO da arma, mesmo sem ter a arma.
local ud_minhas = {}
function coop_lista_sons_armas()
    local t, tem = {}, false
    for _, e in ipairs(saida) do
        if e.k ~= "c" and ud_minhas[e.k] and not t[e.k] then t[e.k] = ud_minhas[e.k]; tem = true end
    end
    return tem and t or nil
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

-- v74: arma que voce nao tem (ou de DLC): os gatilhos (tiro, recarga, cair a capsula...) tem o mesmo numero em
-- todas as armas; o que muda e o evento de som. Entao usa o gatilho de uma arma sua (da mesma familia, se tiver)
-- e troca o evento pelo da arma do parceiro. Se esse evento nao estiver carregado no seu jogo (fica sem som),
-- o script percebe e passa a usar o som da sua arma mesmo.
local por_gatilho, por_gatilho_em = {}, -1000
local function montar_por_gatilho()
    if os.clock() - por_gatilho_em < 3 then return end
    por_gatilho_em = os.clock()
    local idx = {}
    arma_por_nome("")
    for nome, go in pairs(armas_cache) do
        local c = container_de(go, nome)
        if c.cont then
            for id, ti in pairs(c.lista) do
                idx[id] = idx[id] or {}
                table.insert(idx[id], { c = c, nome = nome, ti = ti })
            end
        end
    end
    por_gatilho = idx
end
local function substituto(k, id)
    montar_por_gatilho()
    local l = por_gatilho[id]
    if not l or #l == 0 then return nil end
    local fam, cat = k:sub(1, 4), k:sub(1, 3)
    for _, x in ipairs(l) do if x.nome:sub(1, 4) == fam then return x end end
    for _, x in ipairs(l) do if x.nome:sub(1, 3) == cat then return x end end
    return l[1]
end
local evento_ruim, evento_bom, clones_ti, testes_evento, testando = {}, {}, {}, {}, {}
-- v75: som EXATO da arma que voce nao tem: carrega o arquivo de som dela (o mesmo que a arma do parceiro usa,
-- ex.: snd_cont_wp_4201.user) e toca o gatilho de la. O arquivo leva 1 a 3 s para carregar; ate la vale a reserva.
local ud_dele, ud_cache, ud_ruim, exato_nil = {}, {}, {}, {}
-- correcao auditoria: true quando a tabela ja tem max entradas (limita caches e tabelas de evento
-- indexados por valores que vem do pacote do parceiro)
local function cheia(t, max)
    local n = 0
    for _ in pairs(t) do n = n + 1; if n >= max then return true end end
    return false
end
-- correcao auditoria: marca um valor; com a tabela cheia chaves novas ficam de fora e as antigas continuam valendo
local function marca(t, chave)
    if chave == nil then return end
    if t[chave] == nil and not cheia(t, 256) then t[chave] = true end
end
-- correcao auditoria: contador por valor distinto (teste/exato): no maximo 256 chaves novas
local function incrementa(t, chave)
    if chave == nil then return false end
    if t[chave] == nil then
        if cheia(t, 256) then return false end
        t[chave] = 1
    else
        t[chave] = t[chave] + 1
    end
    return true
end
-- correcao auditoria: caminho de som do parceiro so entra se for do proprio jogo: prefixo do Container,
-- relativo (comeca com "_pasta/"), sem "..", sem "//", sem barra invertida, sem controle, ate 119 caracteres
local function som_path_ok(p)
    if type(p) ~= "string" or #p == 0 or #p >= 120 then return false end
    if p:find("[%c\\]") or p:find("//") or p:find("%.%.") then return false end
    return p:match("^_%w+/Sound/Resource/Container/[%w_./]+%.user$") ~= nil
end
local function ti_exato(k, id)
    local p = ud_dele[k]
    if not p or ud_ruim[p] then return nil end
    local u = ud_cache[p]
    if not u then
        local ok, x = pcall(function() return sdk.create_userdata("soundlib.SoundContainerListData", p) end)
        if not (ok and x) then ud_ruim[p] = true; return nil end
        u = { ud = x:add_ref(), em = os.clock() }
        ud_cache[p] = u
        L("carregando o som da arma " .. k .. " do parceiro")
    end
    if not u.lista then
        local l, n = {}, 0
        local function juntar(d)
            for _, x in ipairs(d:get_field("_UserDataList"):get_elements()) do
                pcall(function()
                    for _, ti in ipairs(x:get_field("_TriggerInfoList"):get_field("_items"):get_elements()) do
                        if ti then l[ti:get_field("_TriggerId")] = ti:add_ref(); n = n + 1 end
                    end
                end)
            end
        end
        pcall(function()
            -- primeiro os sons comuns, depois os da arma (os da arma ganham)
            for _, b in ipairs(u.ud:get_field("_BaseUserDataList"):get_elements()) do if b then juntar(b) end end
            juntar(u.ud)
        end)
        if n > 0 then
            u.lista = l
            L("som da arma " .. k .. " carregado (" .. n .. " sons)")
        elseif os.clock() - u.em > 8 then
            ud_ruim[p] = true -- o arquivo nao existe neste jogo (ex.: DLC que voce nao tem)
            L("o som da arma " .. k .. " nao existe neste jogo: fica o som de reserva")
        end
        if not u.lista then return nil end
    end
    return u.lista[id]
end
local function ti_com_evento(ti, e)
    if type(e) ~= "number" or e == 0 or evento_ruim[e] then return ti, false end
    local okb, base_e = pcall(function() return ti:get_field("_EventId") end)
    if okb and base_e == e then return ti, false end
    local chave = tostring(ti:get_address()) .. ":" .. tostring(e)
    local cl = clones_ti[chave]
    if not cl then
        -- correcao auditoria: no maximo 256 clones guardados (chave = endereco + evento do pacote)
        if cheia(clones_ti, 256) then return ti, false end
        local ok, x = pcall(function()
            local y = ti:call("MemberwiseClone")
            y = y:add_ref()
            y:set_field("_EventId", e)
            return y
        end)
        if not (ok and x) then marca(evento_ruim, e); return ti, false end
        cl = x
        clones_ti[chave] = cl
    end
    return cl, not evento_bom[e]
end
local function conferir_eventos()
    local resta = {}
    for _, t in ipairs(testando) do
        if quadro - t.f >= 12 then
            local pid = 0
            pcall(function() pid = t.req:call("get_PlayingId") or 0 end)
            if pid ~= 0 then
                marca(evento_bom, t.e)
            elseif (testes_evento[t.e] or 0) >= 2 then
                marca(evento_ruim, t.e)
                L("som da arma " .. tostring(t.k) .. " nao esta carregado aqui: usando o som da sua " .. tostring(t.base))
            end
        else resta[#resta + 1] = t end
    end
    testando = resta
end

-- v74: vozes. Com outro personagem (Ada, Ashley, Krauser...) a voz do Leon fica calada e, se o jogo tiver a voz
-- desse personagem carregada na area (ex.: a Ashley que anda com voce), os gemidos sao os dela.
local CONT_VOZ = {
    Ashley = { "chainsaw.SoundCh2a1z0Container", "chainsaw.SoundCh0a1z0Container" },
    Ada = { "chainsaw.SoundCh3a8z0Container" },
    Luis = { "chainsaw.SoundCh2a3z0Container", "chainsaw.SoundCh6i1z0Container" },
    Krauser = { "chainsaw.SoundCh6i2z0Container" },
    HUNK = { "chainsaw.SoundCh6i3z0Container" },
}
local voz_cache, leon_gem_idx = {}, {}
local function voz_de(nome)
    local v = voz_cache[nome]
    if v and os.clock() - v.em < 2 then return v end
    v = { em = os.clock(), gem = {} }
    voz_cache[nome] = v
    for _, tn in ipairs(CONT_VOZ[nome] or {}) do
        pcall(function()
            if not sdk.find_type_definition(tn) then return end
            local cs = cena():call("findComponents(System.Type)", sdk.typeof(tn))
            for _, c in ipairs(cs and cs:get_elements() or {}) do
                if v.cont then break end
                local l = {}
                for _, ti in ipairs(c:get_field("_TriggerInfoList"):get_field("_items"):get_elements()) do
                    if ti and ti:get_field("_OffsetJointHash") == cabeca_hash and ti:get_field("_Limit") == 1 and ti:get_field("_Priority") == 1 then l[#l + 1] = ti end
                end
                if #l > 0 then
                    table.sort(l, function(a, b) return a:get_field("_TriggerId") < b:get_field("_TriggerId") end)
                    v.cont = c:add_ref()
                    for i, ti in ipairs(l) do v.gem[i] = ti:add_ref() end
                end
            end
        end)
        if v.cont then break end
    end
    return v
end
local function tocar_gemido(nome, id, alvo)
    local v = voz_de(nome)
    if not v.cont or #v.gem == 0 then return false end
    local i = leon_gem_idx[id] or ((id % #v.gem) + 1)
    local ti = v.gem[(i - 1) % #v.gem + 1]
    tocando = true
    local ok = pcall(function()
        local req = v.cont:call(SIG_CRIAR, ti, alvo, alvo, 0, false, false, 0, 0, nil, nil, nil, nil)
        if req then
            pcall(function() req:set_field("<Container>k__BackingField", v.cont) end)
            v.cont:call(SIG_TOCAR, req)
        end
    end)
    tocando = false
    return ok
end
-- vozes do Leon caladas no seu corpo enquanto voce esta com outro personagem
local mutados, mudo_aplicado, mudo_corpo = {}, false, 0
local function aplicar_mudo(ligar, corpo)
    for _, ti in ipairs(mutados) do pcall(function() ti:set_field("_Mute", false) end) end
    mutados = {}
    mudo_aplicado, mudo_corpo = ligar, corpo and corpo:get_address() or 0
    if not (ligar and corpo) or cabeca_hash == 0 then return end
    pcall(function()
        local c = container_de(corpo, "eu")
        for _, ti in pairs(c.lista) do
            if ti:get_field("_OffsetJointHash") == cabeca_hash and ti:get_field("_Limit") == 1 and not ti:get_field("_Mute") then
                ti:set_field("_Mute", true)
                mutados[#mutados + 1] = ti
            end
        end
    end)
    L("voz do Leon calada no seu personagem (" .. #mutados .. " falas)")
end
local function mutado(ti)
    local a = ti:get_address()
    for _, x in ipairs(mutados) do if x:get_address() == a then return true end end
    return false
end
re.on_script_reset(function() aplicar_mudo(false, nil) end)

local function salvar_vozes() pcall(json.dump_file, "coop/vozes.json", { calar = calar_leon, personagem = voz_personagem }) end
function coop_vozes_menu()
    local function T(pt, en) if coop_idioma == "en" then return en end return pt end
    local CINZA = 0xFF8C8580
    imgui.text_colored(T("VOZES", "VOICES"), CINZA)
    local m1, v1 = imgui.checkbox(T("Calar a voz do Leon nos outros personagens", "Mute Leon's voice on other characters") .. "##calar", calar_leon)
    if m1 then calar_leon = v1; salvar_vozes() end
    local m2, v2 = imgui.checkbox(T("Gemidos do proprio personagem (se a voz dele estiver na area)", "Character's own grunts (if that voice is loaded in the area)") .. "##vozp", voz_personagem)
    if m2 then voz_personagem = v2; salvar_vozes() end
    local nome = coop_troca_atual and coop_troca_atual() or "Leon"
    if nome ~= "Leon" and voz_personagem then
        local v = voz_de(nome)
        imgui.text_colored(v.cont and T("Voz de " .. nome .. " carregada nesta area.", nome .. "'s voice is loaded in this area.")
            or T("A voz de " .. nome .. " nao esta carregada nesta area (fica so calado).", nome .. "'s voice is not loaded in this area (just muted)."), CINZA)
    end
end

local function tocar(p2, ev)
    local k, id, junta = ev[2], ev[3], ev[4]
    local c, alvo = nil, p2
    local ti, avisar, base_nome, exato = nil, false, nil, nil
    if k == "c" then
        -- v74: voz do Leon num parceiro com outro personagem: gemido do personagem dele, ou nada
        local v = ev[6] or 0
        if v > 0 then
            local nome = coop_placa_personagem or "Leon"
            if coop_eco_ativo and coop_troca_atual then nome = coop_troca_atual() end
            if v == 1 and voz_personagem and nome ~= "Leon" and tocar_gemido(nome, id, p2) then return end
            if calar_leon then return end
        end
        c = container_de(p2, "p2")
        if not (c.cont and c.lista[id]) then
            -- o corpo do Player 2 nao tem esse som: usa o seu corpo, mas com o som no Player 2
            local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
            c = container_de(cm:call("getPlayerContextRef"):call("get_BodyGameObject"), "eu")
        end
        ti = c and c.cont and c.lista[id]
    else
        -- no teste sozinho com F11 (arma de DLC) finge que voce nao tem a arma, para testar o som de reserva
        local go = not (coop_eco_ativo and coop_teste_dlc) and arma_por_nome(k) or nil
        if go then c = container_de(go, k) end
        ti = c and c.cont and c.lista[id]
        if not ti then
            local x = substituto(k, id)
            if x then
                c, base_nome = x.c, x.nome
                local te = ti_exato(k, id)
                if te and not evento_ruim[ev[5]] then
                    ti, avisar, exato = te, not evento_bom[ev[5]], x.ti
                else
                    ti, avisar = ti_com_evento(x.ti, ev[5])
                end
            end
        end
    end
    if not ti then
        perdidos = perdidos + 1
        L(string.format("sem som %s %s (container %s)", tostring(k), tostring(id), c and c.cont and "ok" or "nao achado"))
        return
    end
    local desmutar = k == "c" and #mutados > 0 and mutado(ti)
    if desmutar then pcall(function() ti:set_field("_Mute", false) end) end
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
            -- v75: o jogo recusou o som exato: volta para a reserva agora e nao tenta mais esse evento
            if not req and exato then
                -- correcao auditoria: contador por evento limitado a 256 chaves novas
                if incrementa(exato_nil, ev[5]) and exato_nil[ev[5]] >= 3 then marca(evento_ruim, ev[5]) end
                ti, avisar = exato, false
                req = c.cont:call(SIG_CRIAR, ti, p2, alvo, junta or 0, false, false, 0, 0, nil, nil, nil, nil)
            end
        end
        if req then
            pcall(function() req:set_field("<Container>k__BackingField", c.cont) end)
            c.cont:call(SIG_TOCAR, req)
            -- conferencia so quando pedida (segurar os pedidos na memoria pode pesar)
            if coop_som_conferir and #verificar < 50 then verificar[#verificar + 1] = { req = req:add_ref(), m = metodo, f = quadro } end
            -- v74: som de reserva com o evento da arma do parceiro: confere (2 vezes no maximo) se o jogo tocou
            -- correcao auditoria: o teste por evento so conta ate 256 valores distintos (vem do pacote)
            if avisar and #testando < 8 and (testes_evento[ev[5]] or 0) < 2 and incrementa(testes_evento, ev[5]) then
                testando[#testando + 1] = { req = req:add_ref(), e = ev[5], f = quadro, k = k, base = base_nome }
            end
        end
    end)
    tocando = false
    if desmutar then pcall(function() ti:set_field("_Mute", true) end) end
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
-- v74: arma que voce nao tem: o clarao sai de uma arma de fogo sua (da mesma familia, se tiver)
local function arma_com_clarao(k)
    local fam, cat, qualquer = k:sub(1, 4), k:sub(1, 3), nil
    arma_por_nome("")
    local achou = nil
    for nome, go in pairs(armas_cache) do
        local tem = false
        pcall(function() tem = go:call("getComponent(System.Type)", sdk.typeof("chainsaw.EPVExpertMuzzleFlashCustom")) ~= nil end)
        if tem then
            if nome:sub(1, 4) == fam then return go, nome end
            if nome:sub(1, 3) == cat and not achou then achou = { go, nome } end
            if not qualquer then qualquer = { go, nome } end
        end
    end
    local r = achou or qualquer
    if r then return r[1], r[2] end
    return nil
end
local function clarao(k)
    local arma, nome_el = nil, k
    if not (coop_eco_ativo and coop_teste_dlc) then arma = arma_por_nome(k) end
    if not arma then arma, nome_el = arma_com_clarao(k) end
    if not arma then perdidos = perdidos + 1; return end
    local alvo = cena():call("findGameObject(System.String)", "coop_parceiro_" .. k)
    if not alvo then
        -- correcao auditoria: no maximo 256 armas anotadas (k vem do pacote do parceiro)
        if not boneco_sem_arma[k] and not cheia(boneco_sem_arma, 256) then boneco_sem_arma[k] = true; L("boneco sem a arma " .. k .. " na mao, sem clarao") end
        return
    end
    local ok, err = pcall(function()
        local comp = arma:call("getComponent(System.Type)", sdk.typeof("chainsaw.EPVExpertMuzzleFlashCustom"))
        if not comp then return end
        local el = ultimo_elemento[nome_el]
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
        if #testando > 0 then conferir_eventos() end
        -- v74: vozes. A cada meio segundo ve se voce esta com outro personagem (so com o corpo do Leon)
        if quadro % 30 == 2 or corpo:get_address() ~= mudo_corpo then
            pcall(function()
                if cabeca_hash == 0 then
                    local j = corpo:call("get_Transform"):call("getJointByName", "Head")
                    if j then cabeca_hash = j:call("get_NameHash") or 0 end
                end
                local kind = nil
                pcall(function() kind = ctx:call("get_KindID") end)
                local nome = coop_troca_atual and coop_troca_atual() or "Leon"
                eu_trocado = (kind == nil or kind == 100000) and nome ~= "Leon"
                local querer = eu_trocado and calar_leon
                if querer ~= mudo_aplicado or (querer and corpo:get_address() ~= mudo_corpo) then aplicar_mudo(querer, corpo) end
                mudo_corpo = corpo:get_address()
                if next(leon_gem_idx) == nil and (kind == nil or kind == 100000) and cabeca_hash ~= 0 then
                    local l = {}
                    for id, ti in pairs(container_de(corpo, "eu").lista) do
                        if ti:get_field("_OffsetJointHash") == cabeca_hash and ti:get_field("_Limit") == 1 and ti:get_field("_Priority") == 1 then l[#l + 1] = id end
                    end
                    table.sort(l)
                    for i, id in ipairs(l) do leon_gem_idx[id] = i end
                end
            end)
        end
        if #fila_gemidos > 0 then
            local fila = fila_gemidos
            fila_gemidos = {}
            if eu_trocado and voz_personagem then
                local nome = coop_troca_atual and coop_troca_atual() or "Leon"
                for i = 1, math.min(#fila, 2) do tocar_gemido(nome, fila[i], corpo) end
            end
        end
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
                    if c.cont then
                        novo[c.cont:get_address()] = nome
                        if not ud_minhas[nome] then
                            pcall(function()
                                local u = c.cont:get_field("_UserDataList"):get_field("_items"):get_elements()[1]
                                local p = u and u:call("get_Path")
                                if type(p) == "string" and p:find("%.user$") and #p < 120 then ud_minhas[nome] = p end
                            end)
                        end
                    end
                    local fx = go:call("getComponent(System.Type)", sdk.typeof("chainsaw.EPVExpertMuzzleFlashCustom"))
                    if fx then flash[fx:get_address()] = nome end
                end
                meus_conts, meus_flash = novo, flash
            end)
        end
        if corpo:get_address() ~= meu_corpo then meu_corpo = corpo:get_address(); dono_cache = {} end

        -- v71: a tecla F4 (teste de eco dos seus sons no boneco do parceiro) foi tirada: quem apertava sem
        -- querer ouvia os proprios sons repetidos. O teste so liga com o boneco de mentira do F9 (coop_teste).
        local eco = coop_eco or coop_parceiro_teste ~= nil
        if eco and not eco_antes then eco_n = seq; L("teste ligado (F9/F4), boneco: " .. (achar_parceiro() and nome_go(achar_parceiro()) or "nenhum")) end
        eco_antes = eco
        coop_eco_ativo = eco
        if eco then
            for k, p in pairs(ud_minhas) do ud_dele[k] = p end -- teste sozinho: o "parceiro" usa os seus arquivos de som
            local p2 = achar_parceiro()
            if p2 then
                for _, ev in ipairs(saida) do
                    if ev.n > eco_n and os.clock() - ev.t >= 0.5 then eco_n = ev.n; evento(p2, { ev.n, ev.k, ev.s, ev.j, ev.e or 0, ev.v or 0 }) end
                end
            end
            txt = string.format("som TESTE (eco no boneco%s): %d tocados, %d claroes, %d sem som", p2 and "" or " - aperte F9", tocados, claroes, perdidos)
            return
        end
        if not (coop_ler_remoto and coop_remoto_seq) then txt = "som: posicao.lua antigo"; return end
        if coop_remoto_seq == ultimo_seq_remoto then return end
        ultimo_seq_remoto = coop_remoto_seq
        local r = coop_ler_remoto()
        -- v75: arquivos de som das armas do parceiro (so caminhos de som do proprio jogo)
        if r and type(r.sa) == "table" then
            local n = 0
            for k, p in pairs(r.sa) do
                n = n + 1
                -- correcao auditoria: no maximo 64 entradas olhadas por pacote e 32 caminhos distintos guardados
                if n > 64 then break end
                if type(k) == "string" and k:find("^wp%d+$") and som_path_ok(p)
                    and (ud_dele[k] ~= nil or not cheia(ud_dele, 32)) then ud_dele[k] = p end
            end
        end
        local lista = r and r.sn
        if type(lista) ~= "table" or #lista == 0 then return end
        -- correcao auditoria: o ultimo item pode nao ser tabela (pacote escrito por outro processo)
        local ultimo = lista[#lista]
        local maior = (type(ultimo) == "table" and tonumber(ultimo[1])) or 0
        -- primeiro pacote, ou o parceiro reiniciou o jogo: so marca onde esta, sem tocar o que ja passou
        if not ultimo_n or maior < ultimo_n then ultimo_n = maior; return end
        if not ligado then ultimo_n = maior; return end
        local p2 = achar_parceiro()
        local visivel = false
        if p2 then pcall(function() visivel = p2:call("get_DrawSelf") end) end
        if not visivel then parceiro_go = nil; ultimo_n = maior; return end
        local tocou = 0
        for _, ev in ipairs(lista) do
            -- correcao auditoria: mesmo guard dos irmaos (granadas/armadilhas/animais): ev[1] torto nao compara
            if type(ev) == "table" and type(ev[1]) == "number" and ev[1] > ultimo_n then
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
coop_extras.sa = coop_lista_sons_armas

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
-- correcao auditoria: devolve as refs do REFramework antes de largar as tabelas (padrao do coop_inimigos:
-- add_ref sem release vazava refs em sessao longa; avisa uma vez se este build nao tiver release())
local solto_avisado = false
local function soltar(o)
    if not o then return end
    local ok, e = pcall(function() o:release() end)
    if not ok and not solto_avisado then
        solto_avisado = true
        L("release() indisponivel neste build: " .. tostring(e))
    end
end
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    meu_corpo, dono_cache, meus_conts, meus_flash, corpo_end = nil, {}, {}, {}, 0
    cache_cont, parceiro_go, parceiro_procurado_em = {}, nil, -1000
    armas_cache, armas_lidas_em, por_gatilho, por_gatilho_em = {}, -1000, {}, -1000
    voz_cache = {} -- as vozes caladas do Leon (mutados) ficam, para poder soltar depois
    pendentes_flash, boneco_sem_arma = {}, {}
    -- correcao auditoria: caches de som e tabelas de evento do parceiro tambem zeram (antes ficavam para sempre)
    for _, cl in pairs(clones_ti) do soltar(cl) end
    for _, u in pairs(ud_cache) do
        soltar(u.ud)
        if u.lista then for _, ti in pairs(u.lista) do soltar(ti) end end
    end
    ud_dele, ud_cache, ud_ruim = {}, {}, {}
    clones_ti, evento_ruim, evento_bom, testes_evento, exato_nil = {}, {}, {}, {}, {}
end
