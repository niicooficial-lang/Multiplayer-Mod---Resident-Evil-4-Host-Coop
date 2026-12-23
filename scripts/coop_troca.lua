-- coop_troca.lua: troca a APARENCIA do seu personagem no meio do jogo (F10 > Jogadores).
-- Voce continua se mexendo como o Leon (mesmas animacoes, armas e voz); so a roupa, a cabeca e o cabelo mudam.
-- As pecas novas ficam penduradas no corpo do Leon (mesmas juntas), entao o posicao.lua ja manda
-- elas para o parceiro e o boneco dele mostra o personagem novo. O nome do personagem vai na placa (campo pc).
-- Ideia: so malha (via.render.Mesh), nunca prefab de cabeca (prefab de cabeca solto fecha o jogo).
local PERS = {
    { id = "leon", nome = "Leon" },
    { id = "ashley", nome = "Ashley", raiz = "_Chainsaw", g = "cha1", b = "cha100", p = { "00", "01", "10", "20" } },
    { id = "luis", nome = "Luis", raiz = "_Chainsaw", g = "cha3", b = "cha300", p = { "00", "10", "20" } },
    { id = "ada", nome = "Ada", raiz = "_Mercenaries", g = "cha8", b = "cha800", p = { "00", "10", "20" } },
    { id = "krauser", nome = "Krauser", raiz = "_Mercenaries", g = "chi2", b = "chi200", p = { "00", "10", "21" }, fora = { "l_arm_mat", "r_arm_mat", "body00_mat", "film2_mat", "film_mat" } },
    { id = "hunk", nome = "HUNK", raiz = "_Mercenaries", g = "chi3", b = "chi300", p = { "00", "10" } },
    -- Wesker (chi500) ficou de fora: a roupa existe, mas a malha nao esta neste caminho
}
local POR_ID = {}
for _, p in ipairs(PERS) do POR_ID[p.id] = p end
-- nome da peca igual ao do Leon, para o boneco do parceiro montar do mesmo jeito
local function nome_peca(nn)
    if nn == "00" then return "body" elseif nn:sub(1, 1) == "0" then return "jacket" elseif nn:sub(1, 1) == "1" then return "head" end
    return "hair"
end

local escolhido = "leon"
pcall(function()
    local c = json.load_file("coop/troca.json")
    if c and type(c.id) == "string" and POR_ID[c.id] then escolhido = c.id end
end)
local frame = 0
local criadas = {}        -- { end_go, mesh, n, m, criado }
local montado_para = nil  -- id do personagem montado agora
local corpo_end, pasta_end = nil, nil
local escondidas = {}     -- endereco -> nome das pecas do Leon que este script escondeu (para mostrar de novo)
-- o que este script mudou no Leon fica tambem num arquivo: se os scripts forem reiniciados no meio,
-- a proxima vez desfaz (senao o Leon ficava invisivel e as armas fora do lugar)
-- correcao auditoria: o arquivo e escrito por este script e pode chegar meio escrito: le so se
-- for tabela com esc e itens (as duas coisas que restaurar_pendente le) em forma de tabela
local ok_estado, estado_lido = pcall(json.load_file, "coop/troca_estado.json")
local pendente = ok_estado and type(estado_lido) == "table" and estado_lido or nil
if pendente and (type(pendente.esc) ~= "table" or type(pendente.itens) ~= "table"
    or (not next(pendente.esc) and not next(pendente.itens))) then pendente = nil end
local msg, msg_cor = nil, nil
local salvar_estado = nil
local falhou = {}         -- personagem que nao carregou neste jogo
local cache_res = {}

local function L(m) log.info("[coop_troca] " .. m) end

local function recurso(caminho, tipo)
    if cache_res[caminho] then return cache_res[caminho] end
    local ok, h = pcall(function()
        local r = sdk.create_resource(tipo, caminho)
        if not r then return nil end
        r = r:add_ref()
        local hh = r:create_holder(tipo .. "Holder")
        return hh and hh:add_ref()
    end)
    if ok and h then cache_res[caminho] = h; return h end
    return nil
end

local mk_fld = sdk.find_type_definition("via.GameObject"):get_method("create(System.String, via.Folder)")

-- So mexe em objetos que estao vivos agora: sempre percorre os filhos do corpo do Leon,
-- nunca guarda objeto velho para mexer depois (o jogo pode ter apagado ao trocar de area).
local BASES = {}
for _, p in ipairs(PERS) do if p.b then BASES[#BASES + 1] = "/" .. p.b .. "_" end end
local function caminho_malha(go)
    local m = go:call("getComponent(System.Type)", sdk.typeof("via.render.Mesh"))
    if not m then return nil end
    local p = nil
    pcall(function() p = m:call("getMesh"):call("get_ResourcePath") end)
    return p
end
local function e_de_troca(p)
    for _, b in ipairs(BASES) do if p:find(b, 1, true) then return true end end
    return false
end
local function enderecos_criadas()
    local s = {}
    for _, c in ipairs(criadas) do s[c.end_go] = true end
    return s
end
local function cada_filho(tr, fn)
    local f = tr:call("get_Child")
    while f do
        local go = f:call("get_GameObject")
        local prox = f:call("get_Next")
        if go then fn(go) end
        f = prox
    end
end

-- esconde as pecas de outro personagem que nao sao as de agora (ex.: sobra de antes de trocar de area)
local function limpar_extras(tr)
    local minhas = enderecos_criadas()
    cada_filho(tr, function(go)
        if not minhas[go:get_address()] and go:call("get_DrawSelf") then
            local p = caminho_malha(go)
            if p and e_de_troca(p) then
                go:call("set_DrawSelf", false)
                pcall(function() go:call("set_Name", "coop_apagado") end)
                cada_filho(go:call("get_Transform"), function(f) f:call("set_DrawSelf", false) end)
            end
        end
    end)
end

-- acessorio do Leon (oculos, chapeu...): malha "ac" + numero
function e_acessorio(p) return (p:match("([^/]+)$") or ""):match("^ac%d") ~= nil end
-- esconde as pecas de roupa do Leon (malhas da pasta ch/cha0) e os acessorios dele que estao no corpo
local function esconder_leon(tr)
    cada_filho(tr, function(go)
        if go:call("get_DrawSelf") then
            local p = caminho_malha(go)
            -- v73: so esconde acessorio VESTIDO (oculos etc., preso com as mesmas juntas do corpo).
            -- Acessorio segurado numa junta (lanterna ac0000 na mao esquerda, lanterna da Ashley ac03xx) fica:
            -- antes a lanterna sumia com os outros personagens e a luz dela apagava junto (partes escuras).
            if p and (p:find("/Character/ch/cha0/", 1, true)
                or (e_acessorio(p) and go:call("get_Transform"):call("get_SameJointsConstraint"))) then
                go:call("set_DrawSelf", false)
                escondidas[go:get_address()] = go:call("get_Name") or ""
                if salvar_estado then salvar_estado() end
            end
        end
    end)
end

-- mostra de novo so as pecas do Leon que este script escondeu
local function mostrar_leon(tr)
    if not next(escondidas) then return end
    cada_filho(tr, function(go)
        if escondidas[go:get_address()] and not go:call("get_DrawSelf") then go:call("set_DrawSelf", true) end
    end)
    escondidas = {}
    if salvar_estado then salvar_estado() end
end

-- segurança: se o Leon escolhido nao tem nenhuma peca de roupa aparecendo, mostra as dele que estao escondidas
local conferido_leon = nil
local function garantir_leon_visivel(tr, ce)
    if conferido_leon == ce then return end
    conferido_leon = ce
    local visiveis, escondidas_agora = 0, {}
    cada_filho(tr, function(go)
        local p = caminho_malha(go)
        if p and p:find("/Character/ch/cha0/", 1, true) then
            if go:call("get_DrawSelf") then visiveis = visiveis + 1 else escondidas_agora[#escondidas_agora + 1] = go end
        end
    end)
    if visiveis == 0 and #escondidas_agora > 0 then
        for _, go in ipairs(escondidas_agora) do go:call("set_DrawSelf", true) end
        L("Leon estava invisivel: mostrei " .. #escondidas_agora .. " pecas")
    end
end

-- v72: a troca so vale quando voce esta com o Leon. Na parte em que se controla a Ashley, o corpo do jogador e
-- outro (ch0a1z0, KindID 110000) e as pecas de verdade dela usam a mesma malha cha100 da troca: o limpar_extras
-- achava que eram sobra da troca e escondia todas (Ashley invisivel, so a lanterna e a sombra).
local LEON_KIND = 100000
local NOME_DO_JOGADOR = { [110000] = "Ashley" }
local jogador_leon, jogador_nome = true, nil
local devolvidas_log = nil
-- corpo que nao e o Leon: mostra de novo as pecas de verdade que versoes antigas esconderam (filhos diretos com
-- as mesmas juntas do corpo) e esconde o que sobrou da troca montada em cima dele (corpo solto, sem as mesmas juntas)
local function devolver_pecas_do_jogo(tr)
    local mostradas, tiradas = 0, 0
    cada_filho(tr, function(go)
        local p = caminho_malha(go)
        if not (p and e_de_troca(p)) then return end
        local t = go:call("get_Transform")
        if t:call("get_SameJointsConstraint") then
            if go:call("get_Name") == "coop_apagado" and not go:call("get_DrawSelf") then
                go:call("set_DrawSelf", true)
                cada_filho(t, function(f) f:call("set_DrawSelf", true) end)
                pcall(function() go:call("set_Name", nome_peca(p:match("_(%d%d)%.mesh$") or "00")) end)
                mostradas = mostradas + 1
            end
        elseif go:call("get_DrawSelf") then
            go:call("set_DrawSelf", false)
            pcall(function() go:call("set_Name", "coop_apagado") end)
            cada_filho(t, function(f) f:call("set_DrawSelf", false) end)
            tiradas = tiradas + 1
        end
    end)
    if mostradas + tiradas > 0 then
        devolvidas_log = mostradas .. " pecas do personagem mostradas de novo, " .. tiradas .. " sobras da troca tiradas"
        L(devolvidas_log)
    end
end

local function ler_malha(m)
    local r = {}
    for _, n in ipairs({ "get_MeshReady", "get_HasJoint", "get_LodCount", "get_ReadyToDraw", "get_MaterialReady", "get_Enabled" }) do
        local ok, v = pcall(function() return m:call(n) end)
        r[#r + 1] = n:gsub("get_", "") .. "=" .. (ok and tostring(v) or "erro")
    end
    local okd, d = pcall(function() return m:call("get_GameObject"):call("get_DrawSelf") end)
    r[#r + 1] = "DrawSelf=" .. (okd and tostring(d) or "erro")
    return table.concat(r, " ")
end
-- partes da malha que nao queremos (ex.: braco mutante do Krauser): esconde os materiais com estes nomes
local MATERIAIS_FORA = { "mut", "blade", "claw", "tentacle", "plaga", "parasite", "monster", "arm_b", "deform" }
local function limpar_materiais(m, base, fora)
    local nomes = {}
    local exatos = {}
    for _, f in ipairs(fora or {}) do exatos[f] = true end
    pcall(function()
        local n = m:call("get_MaterialNum") or 0
        for i = 0, n - 1 do
            local nome = tostring(m:call("getMaterialName", i))
            nomes[#nomes + 1] = i .. ":" .. nome
            local baixo = nome:lower()
            local tirar = exatos[baixo]
            for _, f in ipairs(MATERIAIS_FORA) do if baixo:find(f, 1, true) then tirar = true end end
            if tirar then m:call("setMaterialsEnable", i, false); nomes[#nomes] = nomes[#nomes] .. "(fora)" end
        end
    end)
    local partes = nil
    pcall(function() partes = m:call("getPartsEnableCount") end)
    L("materiais " .. base .. " partes=" .. tostring(partes) .. " : " .. table.concat(nomes, ", "))
end

local corpo_novo = nil   -- { tr, end_go } do corpo do personagem novo (a pose dele e copiada do Leon)
local function montar(pers, corpo, pasta)
    local tr = corpo:call("get_Transform")
    corpo_novo = nil
    local tr_corpo_novo = nil
    for _, nn in ipairs(pers.p) do
        local base = pers.raiz .. "/Character/ch/" .. pers.g .. "/" .. pers.b .. "/" .. nn .. "/" .. pers.b .. "_" .. nn
        local h = recurso(base .. ".mesh", "via.render.MeshResource")
        if h then
            local ok, e = pcall(function()
                local nome = nome_peca(nn)
                local go = mk_fld:call(nil, nome, pasta):add_ref()
                go:call(".ctor")
                local m = go:call("createComponent(System.Type)", sdk.typeof("via.render.Mesh")):add_ref()
                m:call(".ctor()")
                m:call("setMesh", h)
                local mt = recurso(base .. ".mdf2", "via.render.MeshMaterialResource")
                if mt then m:call("set_Material", mt) end
                local t = go:call("get_Transform")
                if nome == "body" then
                    -- corpo novo: filho do Leon, sem copiar o tamanho dos ossos dele (senao fica esticado)
                    t:call("set_Parent", tr)
                    t:call("set_SameJointsConstraint", false)
                    t:call("set_LocalPosition", Vector3f.new(0, 0, 0))
                    -- sem giro proprio: ao pendurar, o jogo guardava o giro do Leon naquela hora (corpo ficava virado)
                    local lr = t:call("get_LocalRotation")
                    lr.x, lr.y, lr.z, lr.w = 0, 0, 0, 1
                    t:call("set_LocalRotation", lr)
                    tr_corpo_novo = t
                    corpo_novo = { tr = t, end_go = go:get_address(), pares = nil, criado = frame }
                else
                    -- cabeca e cabelo seguem o corpo NOVO (que ja tem o tamanho certo)
                    t:call("set_Parent", tr_corpo_novo or tr)
                    t:call("set_SameJointsConstraint", true)
                end
                criadas[#criadas + 1] = { end_go = go:get_address(), mesh = m, n = nome, m = base, mt = mt and (base .. ".mdf2"), criado = frame }
                L("peca " .. nome .. " material=" .. tostring(mt ~= nil) .. " " .. ler_malha(m))
                limpar_materiais(m, base, nome == "body" and pers.fora or nil)
            end)
            if not ok then L("peca " .. base .. " falhou: " .. tostring(e)) end
        end
    end
    montado_para = pers.id
    L("montado " .. pers.id .. " (" .. #criadas .. " pecas)")
end

-- liga as juntas do Leon as do corpo novo pelo nome; guarda a posicao "de fabrica" de cada junta do corpo novo
local leon_quadril_ref = nil
-- v77: juntas do braco e da mao (ombro ate a ponta dos dedos)
local function e_do_braco(n)
    if type(n) ~= "string" or not n:find("^[LR]_") then return false end
    for _, k in ipairs({ "Shoulder", "UpperArm", "Forearm", "Hand", "Wep", "Thumb", "IndexF", "MiddleF", "RingF", "PinkyF", "Palm" }) do
        if n:find(k, 3, true) then return true end
    end
    return false
end
-- opcoes da v77 (ficam em coop/troca_opcoes.json): braco igual ao do Leon e quanto abrir os bracos por personagem
local troca_op = { braco_leon = true, abrir = { krauser = 8 } }
pcall(function()
    local a = json.load_file("coop/troca_opcoes.json")
    if type(a) == "table" then
        if a.braco_leon ~= nil then troca_op.braco_leon = a.braco_leon and true or false end
        if type(a.abrir) == "table" then troca_op.abrir = a.abrir end
        if a.apoio ~= nil then troca_op.apoio = a.apoio and true or false end
    end
end)
local function salvar_troca_op() pcall(json.dump_file, "coop/troca_opcoes.json", troca_op) end
-- quaternion {x,y,z,w}: a * b
local function qm(a, b)
    return { a[4] * b[1] + a[1] * b[4] + a[2] * b[3] - a[3] * b[2],
        a[4] * b[2] - a[1] * b[3] + a[2] * b[4] + a[3] * b[1],
        a[4] * b[3] + a[1] * b[2] - a[2] * b[1] + a[3] * b[4],
        a[4] * b[4] - a[1] * b[1] - a[2] * b[2] - a[3] * b[3] }
end
local function qc(a) return { -a[1], -a[2], -a[3], a[4] } end
-- rotacao de cada junta em relacao ao corpo inteiro (sobe pelos pais), na pose em que esta agora
local function modelo(juntas)
    local loc, pai = {}, {}
    for _, j in ipairs(juntas) do
        local n = j:call("get_Name")
        local q = j:call("get_LocalRotation")
        loc[n] = { q.x, q.y, q.z, q.w }
        local pj = j:call("get_Parent")
        pai[n] = pj and pj:call("get_Name") or nil
    end
    local mod = {}
    local function m(n, d)
        if mod[n] then return mod[n] end
        local pn = pai[n]
        local r = (pn and loc[pn] and d < 80) and qm(m(pn, d + 1), loc[n]) or loc[n]
        mod[n] = r
        return r
    end
    for n in pairs(loc) do m(n, 0) end
    return mod, pai
end

local function mapear(tr_leon)
    if not corpo_novo or corpo_novo.pares then return end
    local fj = tr_leon:call("get_Joints"); local dj = corpo_novo.tr:call("get_Joints")
    if not fj or not dj then return end
    local dn = {}
    for _, j in ipairs(dj:get_elements()) do dn[j:call("get_Name")] = j end
    if not next(dn) then return end
    local pares, por_indice, por_nome = {}, {}, {}
    for i, j in ipairs(fj:get_elements()) do
        local n = j:call("get_Name")
        local d = dn[n]
        if d then
            local p = d:call("get_LocalPosition")
            local q = d:call("get_LocalRotation")
            local par = { j, d, n == "Hip", { p.x, p.y, p.z }, { q.x, q.y, q.z, q.w }, n }
            pares[#pares + 1] = par
            por_indice[i] = par
            por_nome[n] = par
        end
    end
    corpo_novo.pares, corpo_novo.por_indice, corpo_novo.por_nome = pares, por_indice, por_nome
    -- pose de fabrica do corpo novo (ainda parado), para comparar com a do Leon
    local okm, e = pcall(function() corpo_novo.mod_novo, corpo_novo.pai_novo = modelo(dj:get_elements()) end)
    if not okm then L("modelo do corpo novo falhou: " .. tostring(e)) end
    -- altura do quadril do Leon parado: a malha do corpo do Leon na pose de fabrica
    if not leon_quadril_ref then
        pcall(function()
            cada_filho(tr_leon, function(go)
                if go:call("get_Name") == "body" and not leon_quadril_ref then
                    local p = caminho_malha(go)
                    if p and p:find("/ch/cha0/", 1, true) then leon_quadril_ref = p end
                end
            end)
        end)
    end
    L("juntas ligadas: " .. #pares)
end

-- escala do quadril: corpo novo / Leon (os dois na pose de fabrica)
local escala = nil
local ref_go = nil
local function calcular_escala(pasta)
    if escala or not corpo_novo or not corpo_novo.pares then return end
    local hip_novo = nil
    for _, p in ipairs(corpo_novo.pares) do if p[3] then hip_novo = p[4] end end
    if not hip_novo then escala = 1; return end
    if not ref_go and leon_quadril_ref then
        pcall(function()
            local go = mk_fld:call(nil, "coop_troca_ref", pasta):add_ref()
            go:call(".ctor")
            go:call("set_DrawSelf", false)
            local m = go:call("createComponent(System.Type)", sdk.typeof("via.render.Mesh")):add_ref()
            m:call(".ctor()")
            m:call("setMesh", recurso(leon_quadril_ref, "via.render.MeshResource"))
            ref_go = go
        end)
        return
    end
    local y = nil
    local mod_leon = nil
    local okm, e = pcall(function()
        local js = ref_go:call("get_Transform"):call("get_Joints"):get_elements()
        for _, j in ipairs(js) do
            if j:call("get_Name") == "Hip" then y = j:call("get_LocalPosition").y end
        end
        mod_leon = modelo(js)
    end)
    if not okm then L("modelo do Leon falhou: " .. tostring(e)) end
    -- diferenca de giro de fabrica em cada junta: O = Leon^-1 * novo (no espaco do corpo)
    -- no jogo: novo_local = O_pai^-1 * leon_local * O  (assim a mao do personagem novo aponta como a do Leon)
    local mn, pai = corpo_novo.mod_novo, corpo_novo.pai_novo
    local n_bind, maior, maior_n = 0, 0, "-"
    if mod_leon and mn then
        local O = {}
        for n, a in pairs(mn) do if mod_leon[n] then O[n] = qm(qc(mod_leon[n]), a) end end
        for _, p in ipairs(corpo_novo.pares) do
            local o = O[p[6]]
            if o then
                p[7] = o
                p[8] = (pai[p[6]] and O[pai[p[6]]]) or { 0, 0, 0, 1 }
                -- v77: braco e mao copiam o giro do Leon direto (sem a pose de fabrica do personagem), senao a
                -- mao fica virada diferente da do Leon e a arma nao encaixa; e o Krauser fica de bracos colados
                p[9] = e_do_braco(p[6])
                p[10] = pai[p[6]] and e_do_braco(pai[p[6]]) or false
                n_bind = n_bind + 1
                local ang = 2 * math.deg(math.acos(math.min(1, math.abs(o[4]))))
                if ang > maior then maior, maior_n = ang, p[6] end
            end
        end
    end
    L(string.format("juntas com giro convertido: %d (maior diferenca %.0f graus em %s)", n_bind, maior, maior_n))
    if y and y > 0.1 then escala = hip_novo[2] / y else escala = 1 end
    L(string.format("escala do quadril %.3f (novo %.3f / Leon %s)", escala, hip_novo[2], tostring(y)))
end

-- gira o vetor v pelo inverso do quaternion q (passa do mundo para o espaco da junta)
local function girar_inverso(q, vx, vy, vz)
    local qx, qy, qz, qw = -q.x, -q.y, -q.z, q.w
    local tx, ty, tz = 2 * (qy * vz - qz * vy), 2 * (qz * vx - qx * vz), 2 * (qx * vy - qy * vx)
    return vx + qw * tx + (qy * tz - qz * ty), vy + qw * ty + (qz * tx - qx * tz), vz + qw * tz + (qx * ty - qy * tx)
end

-- armas, granadas e acessorios do Leon ficam presos nas juntas DELE (mais altas/largas).
-- Aqui cada um anda a diferenca entre a junta do Leon e a mesma junta do corpo novo.
local itens_base = {}   -- endereco do item -> { x, y, z } posicao local original (que o jogo usa)
local estado_sujo = false
salvar_estado = function() estado_sujo = true end
local function gravar_estado()
    estado_sujo = false
    local esc, it = {}, {}
    for _, n in pairs(escondidas) do esc[#esc + 1] = n end
    for _, b in pairs(itens_base) do
        if b.nome then it[b.nome] = { b.x, b.y, b.z, b.r and b.r[1], b.r and b.r[2], b.r and b.r[3], b.r and b.r[4] } end
    end
    pcall(json.dump_file, "coop/troca_estado.json", { esc = esc, itens = it })
end
-- desfaz o que ficou de antes de reiniciar os scripts (pelo nome, so no corpo do Leon de agora)
local function restaurar_pendente(tr)
    local esc = {}
    for _, n in ipairs(pendente.esc or {}) do esc[n] = true end
    local it = pendente.itens or {}
    local n_esc, n_it = 0, 0
    cada_filho(tr, function(go)
        local nome = go:call("get_Name") or ""
        if esc[nome] and not go:call("get_DrawSelf") then
            local p = caminho_malha(go)
            if p and (p:find("/Character/ch/cha0/", 1, true) or e_acessorio(p)) then go:call("set_DrawSelf", true); n_esc = n_esc + 1 end
        end
        local b = it[nome]
        if b then
            local t = go:call("get_Transform")
            local lp = t:call("get_LocalPosition")
            lp.x, lp.y, lp.z = b[1], b[2], b[3]
            t:call("set_LocalPosition", lp)
            if b[7] then
                local lr = t:call("get_LocalRotation")
                lr.x, lr.y, lr.z, lr.w = b[4], b[5], b[6], b[7]
                t:call("set_LocalRotation", lr)
            end
            n_it = n_it + 1
        end
    end)
    L("desfeito o que ficou de antes: " .. n_esc .. " pecas do Leon, " .. n_it .. " itens")
    pendente = nil
    escondidas, itens_base = {}, {}
    salvar_estado()
end
MAO_DO_ENCAIXE = { R_Wep = "R_Hand", L_Wep = "L_Hand" }
-- v77: ajuste fino da arma na mao, por personagem (em cm, nos eixos da mao). A mao de cada um tem outro
-- tamanho que a do Leon, entao a arma pode ficar um pouco fora do cabo. Fica em coop/troca_ajuste.json.
local ajuste_mao = {}
pcall(function() local a = json.load_file("coop/troca_ajuste.json"); if type(a) == "table" then ajuste_mao = a end end)
local function ajuste_de(id)
    local a = ajuste_mao[id]
    if type(a) ~= "table" then return 0, 0, 0 end
    return (tonumber(a[1]) or 0) / 100, (tonumber(a[2]) or 0) / 100, (tonumber(a[3]) or 0) / 100
end
local function ajustar_itens(tr_leon)
    local minhas = enderecos_criadas()
    local vistos = {}
    -- v77: olhando pela luneta (camera colada na mao do Leon) a arma fica EXATAMENTE onde o jogo pos,
    -- senao o tubo da luneta sai do centro e tampa a visao
    local na_luneta = false
    pcall(function()
        local mao = corpo_novo.por_nome["R_Hand"]
        local cp = sdk.get_primary_camera():call("get_GameObject"):call("get_Transform"):call("get_Position")
        local hp = mao[1]:call("get_Position")
        local dx, dy, dz = cp.x - hp.x, cp.y - hp.y, cp.z - hp.z
        na_luneta = dx * dx + dy * dy + dz * dz < 0.45 * 0.45
    end)
    cada_filho(tr_leon, function(go)
        local a = go:get_address()
        if minhas[a] then return end
        if not go:call("get_DrawSelf") then
            -- correcao auditoria (M9): item oculto com base guardada continua "visto": sem isso o prune
            -- la embaixo apagava a base, e ao reaparecer a posicao JA deslocada virava base nova e o
            -- deslocamento era somado de novo (a arma andava a cada holster/troca de personagem)
            if itens_base[a] then vistos[a] = true end
            return
        end
        local t = go:call("get_Transform")
        if t:call("get_SameJointsConstraint") then return end
        local pj = t:call("get_ParentJoint")
        local par = pj and pj ~= "" and corpo_novo.por_nome[pj]
        if not par then return end
        -- arma na mao: o encaixe (R_Wep) de cada personagem nao serve de guia; a MAO sim
        local ref = (MAO_DO_ENCAIXE[pj] and corpo_novo.por_nome[MAO_DO_ENCAIXE[pj]]) or par
        vistos[a] = true
        local lp = t:call("get_LocalPosition")
        local lr = t:call("get_LocalRotation")
        local b = itens_base[a]
        -- primeira vez, ou o proprio jogo mexeu no item (valor diferente do que pusemos): guarda de novo
        -- v75: posicao e giro conferidos SEPARADOS. Ao mirar com luneta o jogo mexe so no giro da arma; antes
        -- isso fazia guardar tambem a posicao que nos tinhamos deslocado, e a cada mira a arma (e a visao da
        -- luneta) descia mais um pouco, ate trocar de arma.
        if not b then
            b = { x = lp.x, y = lp.y, z = lp.z, r = { lr.x, lr.y, lr.z, lr.w }, nome = go:call("get_Name") }
            itens_base[a] = b
            salvar_estado()
        else
            local mudou = false
            if math.abs(lp.x - b.px) + math.abs(lp.y - b.py) + math.abs(lp.z - b.pz) > 0.0005 then
                b.x, b.y, b.z = lp.x, lp.y, lp.z; mudou = true
            end
            if math.abs(lr.x - b.prx) + math.abs(lr.y - b.pry) + math.abs(lr.z - b.prz) + math.abs(lr.w - b.prw) > 0.0005 then
                b.r = { lr.x, lr.y, lr.z, lr.w }; mudou = true
            end
            if mudou then salvar_estado() end
        end
        -- o item fica na junta NOVA do mesmo jeito que estava na do Leon (a mao/encaixe de cada personagem
        -- aponta um pouco diferente, entao o item gira junto com ela)
        -- a malha da mao nova esta virada igual a do Leon (o giro ja foi convertido), entao o item
        -- mantem o giro e so anda a distancia entre a mao do Leon e a mao nova
        local lw = par[1]:call("get_Rotation")
        local pl, pn = ref[1]:call("get_Position"), ref[2]:call("get_Position")
        local dx, dy, dz = girar_inverso(lw, pn.x - pl.x, pn.y - pl.y, pn.z - pl.z)
        lp.x, lp.y, lp.z = b.x + dx, b.y + dy, b.z + dz
        if na_luneta and MAO_DO_ENCAIXE[pj] then
            lp.x, lp.y, lp.z = b.x, b.y, b.z
        elseif MAO_DO_ENCAIXE[pj] and montado_para then
            local ax, ay, az = ajuste_de(montado_para)
            lp.x, lp.y, lp.z = lp.x + ax, lp.y + ay, lp.z + az
        end
        t:call("set_LocalPosition", lp)
        lr.x, lr.y, lr.z, lr.w = b.r[1], b.r[2], b.r[3], b.r[4]
        t:call("set_LocalRotation", lr)
        b.px, b.py, b.pz = lp.x, lp.y, lp.z
        b.prx, b.pry, b.prz, b.prw = lr.x, lr.y, lr.z, lr.w
    end)
    for a in pairs(itens_base) do if not vistos[a] then itens_base[a] = nil end end
end
-- devolve os itens para o lugar original (quando volta para o Leon)
local function soltar_itens(tr_leon)
    if not next(itens_base) then return end
    cada_filho(tr_leon, function(go)
        local b = itens_base[go:get_address()]
        if b then
            local t = go:call("get_Transform")
            local lp = t:call("get_LocalPosition")
            lp.x, lp.y, lp.z = b.x, b.y, b.z
            t:call("set_LocalPosition", lp)
            if b.r then
                local lr = t:call("get_LocalRotation")
                lr.x, lr.y, lr.z, lr.w = b.r[1], b.r[2], b.r[3], b.r[4]
                t:call("set_LocalRotation", lr)
            end
        end
    end)
    itens_base = {}
    salvar_estado()
end

-- quaternions como 4 numeros: a * b
local function qmul(ax, ay, az, aw, bx, by, bz, bw)
    return aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz
end
-- passa o giro do Leon para o esqueleto novo: novo = O_pai^-1 * leon_agora * O (O = diferenca de fabrica)
-- (assim, se os ossos dos dois personagens apontam para lados diferentes na pose de fabrica, nao entorta)
local Q_ID = { 0, 0, 0, 1 }
local function rot_novo(p, q)
    local o, op = p[7], p[8]
    if not o then return q.x, q.y, q.z, q.w end
    if troca_op.braco_leon then
        if p[9] then o = Q_ID end
        if p[10] then op = Q_ID end
    end
    local ax, ay, az, aw = qmul(-op[1], -op[2], -op[3], op[4], q.x, q.y, q.z, q.w)
    return qmul(ax, ay, az, aw, o[1], o[2], o[3], o[4])
end

-- v77: abre os bracos para os lados (o Krauser e mais largo que o Leon e os bracos entravam no corpo).
-- Gira o braco em volta do eixo da frente do corpo, no sentido que leva o braco caido para fora.
local function rodar_v(q, x, y, z)
    local tx, ty, tz = 2 * (q[2] * z - q[3] * y), 2 * (q[3] * x - q[1] * z), 2 * (q[1] * y - q[2] * x)
    return x + q[4] * tx + (q[2] * tz - q[3] * ty), y + q[4] * ty + (q[3] * tx - q[1] * tz), z + q[4] * tz + (q[1] * ty - q[2] * tx)
end
local function abrir_bracos(graus, tr_leon)
    local pn = corpo_novo.por_nome
    local pr, pl = pn["R_UpperArm"], pn["L_UpperArm"]
    if not pr or not pl then return end
    local a = tr_leon:call("get_Rotation")
    local fx, fy, fz = rodar_v({ a.x, a.y, a.z, a.w }, 0, 0, 1)
    local cx, cy, cz = fz, 0, -fx -- frente x baixo: para onde o "baixo" anda ao girar em volta da frente
    local ppr, ppl = pr[1]:call("get_Position"), pl[1]:call("get_Position")
    for lado, p in ipairs({ pr, pl }) do
        local sx, sy, sz = ppr.x - ppl.x, ppr.y - ppl.y, ppr.z - ppl.z
        if lado == 2 then sx, sy, sz = -sx, -sy, -sz end
        local ang = math.rad(graus)
        if cx * sx + cy * sy + cz * sz < 0 then ang = -ang end
        local s, c = math.sin(ang / 2), math.cos(ang / 2)
        local R = { fx * s, fy * s, fz * s, c }
        local lw = p[1]:call("get_Rotation")
        local W = { lw.x, lw.y, lw.z, lw.w }
        if not (troca_op.braco_leon and p[9]) and p[7] then W = qm(W, p[7]) end
        local D = qm(qm(qc(W), R), W)
        p[11] = D
        local q = p[2]:call("get_LocalRotation")
        q.x, q.y, q.z, q.w = qmul(q.x, q.y, q.z, q.w, D[1], D[2], D[3], D[4])
        p[2]:call("set_LocalRotation", q)
    end
end

-- v78: mao de apoio. O braco de cada personagem tem outro tamanho que o do Leon, entao copiando so o giro a
-- mao esquerda ficava longe do guarda-mao. Aqui o braco esquerdo e dobrado (IK de 2 ossos) para a mao ficar
-- no mesmo lugar em relacao a arma que a mao do Leon fica. Tudo e calculado a partir do Spine_2 (os dois
-- corpos tem tronco de tamanho diferente, mas a diferenca se cancela).
local function q_de(v) return { v.x, v.y, v.z, v.w } end
local function vsub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function vadd(a, b) return { a[1] + b[1], a[2] + b[2], a[3] + b[3] } end
local function vlen(a) return math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]) end
local function vnorm(a) local l = vlen(a); if l < 1e-6 then return { 0, 0, 0 }, 0 end return { a[1] / l, a[2] / l, a[3] / l }, l end
local function vdot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function vcross(a, b) return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] } end
local function rv(q, v) local x, y, z = rodar_v(q, v[1], v[2], v[3]); return { x, y, z } end
local function eixo_ang(e, ang) local s = math.sin(ang / 2); return { e[1] * s, e[2] * s, e[3] * s, math.cos(ang / 2) } end
local function cl1(x) if x > 1 then return 1 elseif x < -1 then return -1 end return x end
local APOIO_JUNTAS = { "Spine_2", "L_Shoulder", "L_UpperArm", "L_Forearm", "L_Hand", "R_Shoulder", "R_UpperArm", "R_Forearm", "R_Hand" }
local function limpar_apoio()
    local pn = corpo_novo and corpo_novo.por_nome
    if not pn then return end
    for _, n in ipairs({ "L_Shoulder", "L_UpperArm", "L_Forearm", "L_Hand" }) do if pn[n] then pn[n][12] = nil end end
end
local function mao_de_apoio()
    local pn = corpo_novo.por_nome
    for _, n in ipairs(APOIO_JUNTAS) do if not pn[n] or not pn[n][4] then return limpar_apoio() end end
    local s2 = pn["Spine_2"]
    local Xs2 = (troca_op.braco_leon and s2[9]) and Q_ID or (s2[7] or Q_ID)
    local ps2 = s2[1]:call("get_Position")
    local Ws2 = qm(q_de(s2[1]:call("get_Rotation")), Xs2)
    -- corpo novo: posicoes e giros a partir do Spine_2, com os giros que acabamos de pôr
    local function cadeia(lista)
        local W, P, res = Ws2, { 0, 0, 0 }, {}
        for _, n in ipairs(lista) do
            local p = pn[n]
            P = vadd(P, rv(W, p[4]))
            local l = q_de(p[2]:call("get_LocalRotation"))
            local Wp = W
            W = qm(W, l)
            res[n] = { P = P, W = W, l = l, Wp = Wp }
        end
        return res
    end
    local E = cadeia({ "L_Shoulder", "L_UpperArm", "L_Forearm", "L_Hand" })
    local D = cadeia({ "R_Shoulder", "R_UpperArm", "R_Forearm", "R_Hand" })
    local function leon(n) local v = pn[n][1]:call("get_Position"); return { v.x - ps2.x, v.y - ps2.y, v.z - ps2.z } end
    local lh, rh = leon("L_Hand"), leon("R_Hand")
    -- so quando o Leon esta com as duas maos juntas (segurando a arma com as duas)
    local dist = vlen(vsub(lh, rh))
    local peso = 1
    if dist > 0.7 then return limpar_apoio() elseif dist > 0.5 then peso = (0.7 - dist) / 0.2 end
    -- a arma andou o mesmo que a mao direita; a mao esquerda vai junto
    local A, B, C = E["L_UpperArm"].P, E["L_Forearm"].P, E["L_Hand"].P
    local W_mao = E["L_Hand"].W -- a mao fica virada assim no fim (igual a do Leon)
    local T = vadd(lh, vsub(D["R_Hand"].P, rh))
    T = { C[1] + (T[1] - C[1]) * peso, C[2] + (T[2] - C[2]) * peso, C[3] + (T[3] - C[3]) * peso }
    local lab, lcb = vlen(vsub(B, A)), vlen(vsub(C, B))
    if lab < 0.01 or lcb < 0.01 then return limpar_apoio() end
    -- braco curto demais para chegar (Ada, Ashley): o ombro vai um pouco para frente, ate 20 graus
    local ps = pn["L_Shoulder"]
    ps[12] = nil
    local falta = vlen(vsub(T, A)) - (lab + lcb - 0.005)
    if falta > 0 then
        local S = E["L_Shoulder"].P
        local u, lu = vnorm(vsub(A, S))
        local v = vnorm(vsub(T, S))
        local ex, lx = vnorm(vcross(u, v))
        if lx > 1e-5 and lu > 0.02 then
            local ang = math.min(math.acos(cl1(vdot(u, v))), math.rad(20), falta / lu)
            local sh = E["L_Shoulder"]
            local ls = qm(sh.l, qm(qm(qc(sh.W), eixo_ang(ex, ang)), sh.W))
            local q = ps[2]:call("get_LocalRotation")
            q.x, q.y, q.z, q.w = ls[1], ls[2], ls[3], ls[4]
            ps[2]:call("set_LocalRotation", q)
            ps[12] = ls
            E = cadeia({ "L_Shoulder", "L_UpperArm", "L_Forearm", "L_Hand" })
            A, B, C = E["L_UpperArm"].P, E["L_Forearm"].P, E["L_Hand"].P
        end
    end
    local lat = math.max(0.02, math.min(vlen(vsub(T, A)), lab + lcb - 0.002))
    local nca, nba = vnorm(vsub(C, A)), vnorm(vsub(B, A))
    local nab, ncb = vnorm(vsub(A, B)), vnorm(vsub(C, B))
    local nta = vnorm(vsub(T, A))
    local ac_ab_0 = math.acos(cl1(vdot(nca, nba)))
    local ba_bc_0 = math.acos(cl1(vdot(nab, ncb)))
    local ac_at_0 = math.acos(cl1(vdot(nca, nta)))
    local ac_ab_1 = math.acos(cl1((lcb * lcb - lab * lab - lat * lat) / (-2 * lab * lat)))
    local ba_bc_1 = math.acos(cl1((lat * lat - lab * lab - lcb * lcb) / (-2 * lab * lcb)))
    local e0, l0 = vnorm(vcross(vsub(C, A), vsub(B, A)))
    if l0 < 1e-5 then return limpar_apoio() end -- braco esticado reto: sem plano para dobrar
    local e1, l1 = vnorm(vcross(vsub(C, A), vsub(T, A)))
    local R0 = eixo_ang(e0, ac_ab_1 - ac_ab_0)
    local R1 = eixo_ang(e0, ba_bc_1 - ba_bc_0)
    local R2 = l1 > 1e-6 and eixo_ang(e1, ac_at_0) or Q_ID
    local ua, fa, mh = E["L_UpperArm"], E["L_Forearm"], E["L_Hand"]
    -- local novo = local * (W^-1 * giro_no_mundo * W)
    local la = qm(ua.l, qm(qm(qc(ua.W), qm(R0, R2)), ua.W))
    local lb = qm(fa.l, qm(qm(qc(fa.W), R1), fa.W))
    local WA = qm(ua.Wp, la)
    local WB = qm(WA, lb)
    local lh2 = qm(qc(WB), W_mao) -- a mao fica virada como estava (igual a do Leon)
    for n, q4 in pairs({ L_UpperArm = la, L_Forearm = lb, L_Hand = lh2 }) do
        local p = pn[n]
        local q = p[2]:call("get_LocalRotation")
        q.x, q.y, q.z, q.w = q4[1], q4[2], q4[3], q4[4]
        p[2]:call("set_LocalRotation", q)
        p[12] = q4
    end
end

-- todo quadro, depois da animacao: o corpo novo copia so a ROTACAO das juntas do Leon
local function copiar_pose(com_itens)
    if not corpo_novo or not corpo_novo.pares then return end
    pcall(function()
        -- confere que o Leon ainda e o mesmo (nunca mexe em objeto que pode ter sido apagado)
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local corpo = cm:call("getPlayerContextRef"):call("get_BodyGameObject")
        if not corpo or corpo:get_address() ~= corpo_end then return end
        local k = escala or 1
        -- o corpo novo fica sempre alinhado com o corpo do Leon (sem giro nem deslocamento proprio)
        local tn = corpo_novo.tr
        local lr = tn:call("get_LocalRotation")
        if math.abs(lr.w) < 0.99999 then
            lr.x, lr.y, lr.z, lr.w = 0, 0, 0, 1
            tn:call("set_LocalRotation", lr)
        end
        local lp0 = tn:call("get_LocalPosition")
        if math.abs(lp0.x) + math.abs(lp0.y) + math.abs(lp0.z) > 0.0001 then
            lp0.x, lp0.y, lp0.z = 0, 0, 0
            tn:call("set_LocalPosition", lp0)
        end
        for _, p in ipairs(corpo_novo.pares) do
            local q = p[1]:call("get_LocalRotation")
            q.x, q.y, q.z, q.w = rot_novo(p, q)
            p[2]:call("set_LocalRotation", q)
            if p[3] then
                local v = p[1]:call("get_LocalPosition")
                v.x, v.y, v.z = v.x * k, v.y * k, v.z * k
                p[2]:call("set_LocalPosition", v)
            end
        end
        local ab = montado_para and tonumber(troca_op.abrir[montado_para]) or 0
        if ab and math.abs(ab) > 0.05 then
            pcall(abrir_bracos, ab, corpo:call("get_Transform"))
        else
            local pn = corpo_novo.por_nome
            if pn["R_UpperArm"] then pn["R_UpperArm"][11] = nil end
            if pn["L_UpperArm"] then pn["L_UpperArm"][11] = nil end
        end
        if troca_op.apoio ~= false then
            local okm = pcall(mao_de_apoio)
            if not okm then limpar_apoio() end
        else
            limpar_apoio()
        end
        -- armas so no fim do quadro, quando as juntas do corpo novo ja estao no lugar (senao ficam atrasadas)
        if com_itens and coop_troca_mover_itens ~= false then ajustar_itens(corpo:call("get_Transform")) end
    end)
end
re.on_pre_application_entry("LateUpdateBehavior", function() copiar_pose(false) end)
re.on_pre_application_entry("PrepareRendering", function() copiar_pose(true) end)

-- para o parceiro: troca as posicoes das juntas do pacote pelas do corpo novo (mesma ordem das juntas do Leon)
local function r3(v) return math.floor(v * 1000 + 0.5) / 1000 end
local function jp_novo()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    local tr = cm:call("getPlayerContextRef"):call("get_BodyGameObject"):call("get_Transform")
    local jp = {}
    local k = escala or 1
    for i, j in ipairs(tr:call("get_Joints"):get_elements()) do
        local par = corpo_novo and corpo_novo.por_indice and corpo_novo.por_indice[i]
        local x, y, z
        if par and not par[3] then
            x, y, z = par[4][1], par[4][2], par[4][3]
        else
            local v = j:call("get_LocalPosition")
            x, y, z = v.x, v.y, v.z
            if par then x, y, z = x * k, y * k, z * k end
        end
        jp[#jp + 1] = r3(x); jp[#jp + 1] = r3(y); jp[#jp + 1] = r3(z)
    end
    return jp
end

local function jr_novo()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    local tr = cm:call("getPlayerContextRef"):call("get_BodyGameObject"):call("get_Transform")
    local jr = {}
    for i, j in ipairs(tr:call("get_Joints"):get_elements()) do
        local par = corpo_novo and corpo_novo.por_indice and corpo_novo.por_indice[i]
        local q = j:call("get_LocalRotation")
        local x, y, z, w = q.x, q.y, q.z, q.w
        if par then
            x, y, z, w = rot_novo(par, q)
            local D = par[11]
            if D then x, y, z, w = qmul(x, y, z, w, D[1], D[2], D[3], D[4]) end
            local F = par[12] -- v78: braco esquerdo dobrado para a mao de apoio
            if F then x, y, z, w = F[1], F[2], F[3], F[4] end
        end
        jr[#jr + 1] = r3(x); jr[#jr + 1] = r3(y); jr[#jr + 1] = r3(z); jr[#jr + 1] = r3(w)
    end
    return jr
end

-- a lista de pecas que vai para o parceiro: cabeca e cabelo novos ficam dentro do corpo novo,
-- entao entram aqui a mais (o posicao.lua so olha os filhos diretos do Leon)
local pv_original, meu_pv = nil, nil
meu_pv = function(tr)
    local l = pv_original(tr)
    if montado_para then
        -- o parceiro monta as armas nas juntas do boneco (que ja tem o tamanho certo): manda a posicao original
        local base_por_nome = {}
        for _, b in pairs(itens_base) do if b.nome then base_por_nome[b.nome] = b end end
        for _, p in ipairs(l) do
            local b = not p.pai and not p.s and base_por_nome[p.n]
            if b and p.lp then p.lp = { b.x, b.y, b.z } end
        end
        for _, c in ipairs(criadas) do
            if c.n ~= "body" then
                l[#l + 1] = { n = c.n, m = c.m .. ".mesh", mt = c.mt, s = true, pj = "", lp = { 0, 0, 0 }, lr = { 0, 0, 0, 1 } }
            end
        end
    end
    return l
end

-- 1 s depois de montar, confere se a malha do corpo entrou de verdade; se nao, volta para o Leon.
-- So conta como falha o sinal de arquivo que nao existe (sem juntas e sem nivel de detalhe).
-- teste (so escreve no log): 2 s depois de montar, compara o giro de cada junta do Leon com a do corpo novo
local function ang_q(a, b)
    local d = math.abs(a[1] * b[1] + a[2] * b[2] + a[3] * b[3] + a[4] * b[4])
    return 2 * math.deg(math.acos(math.min(1, d)))
end
local function qt(q) return { q.x, q.y, q.z, q.w } end
function diagnostico(tr_leon)
    if not corpo_novo or not corpo_novo.pares or not escala or corpo_novo.diag_feito then return end
    corpo_novo.diag_t = (corpo_novo.diag_t or 0) + 1
    if corpo_novo.diag_t < 12 then return end
    corpo_novo.diag_feito = true
    pcall(function()
        -- 1) jeito que o jogo junta os giros: mundo = pai * local (e1) ou local * pai (e2)?
        local e1, e2, n = 0, 0, 0
        local js = tr_leon:call("get_Joints"):get_elements()
        for _, j in ipairs(js) do
            local pj = j:call("get_Parent")
            if pj then
                local w, wp, l = qt(j:call("get_Rotation")), qt(pj:call("get_Rotation")), qt(j:call("get_LocalRotation"))
                e1 = e1 + ang_q(w, qm(wp, l)); e2 = e2 + ang_q(w, qm(l, wp)); n = n + 1
            end
        end
        L(string.format("diag ordem: %d juntas com pai, erro medio pai*local=%.1f local*pai=%.1f", n, n > 0 and e1 / n or -1, n > 0 and e2 / n or -1))
        -- 2) corpo novo segue o Leon? erro = giro mundo novo vs giro mundo Leon * O
        local lista = {}
        for _, p in ipairs(corpo_novo.pares) do
            local lw, nw = qt(p[1]:call("get_Rotation")), qt(p[2]:call("get_Rotation"))
            local o = p[7] or { 0, 0, 0, 1 }
            local lpos, npos = p[1]:call("get_Position"), p[2]:call("get_Position")
            local dist = math.sqrt((lpos.x - npos.x) ^ 2 + (lpos.y - npos.y) ^ 2 + (lpos.z - npos.z) ^ 2)
            lista[#lista + 1] = { p[6], ang_q(nw, qm(lw, o)), ang_q(nw, lw), dist, ang_q(o, { 0, 0, 0, 1 }) }
        end
        table.sort(lista, function(a, b) return a[2] > b[2] end)
        local t = {}
        for i = 1, math.min(10, #lista) do
            local x = lista[i]
            t[#t + 1] = string.format("%s err=%.0f semO=%.0f dist=%.3f O=%.0f", x[1], x[2], x[3], x[4], x[5])
        end
        L("diag juntas (" .. tostring(montado_para) .. "): " .. table.concat(t, " | "))
        -- 3) o que esta pendurado no Leon (para achar oculos e acessorios)
        local it = {}
        local minhas = enderecos_criadas()
        cada_filho(tr_leon, function(go)
            if minhas[go:get_address()] then return end
            local tt = go:call("get_Transform")
            local pm = caminho_malha(go) or "-"
            it[#it + 1] = string.format("%s[%s]{%s}%s%s", tostring(go:call("get_Name")), tostring(tt:call("get_ParentJoint")),
                pm:match("([^/]+)$") or pm, go:call("get_DrawSelf") and "" or "(oculto)", tt:call("get_SameJointsConstraint") and "(sj)" or "")
        end)
        L("diag itens: " .. table.concat(it, " | "))
    end)
end

-- v75: a malha do corpo novo ja carregou (tem juntas ou nivel de detalhe)
local function malha_pronta(c)
    local okj, tem_junta = pcall(function() return c.mesh:call("get_HasJoint") end)
    local okl, lods = pcall(function() return c.mesh:call("get_LodCount") end)
    return (okj and tem_junta == true) or (okl and (lods or 0) > 0)
end
local function corpo_pronto()
    for _, c in ipairs(criadas) do if c.n == "body" then return malha_pronta(c) end end
    return false
end
local function conferir()
    for _, c in ipairs(criadas) do
        -- v75: espera ate 5 s pela malha (antes 1 s). Na primeira troca da sessao o jogo ainda estava lendo o
        -- arquivo, o script achava que nao existia e voltava para o Leon, e so funcionava depois do Reset scripts.
        if not c.conferido and frame - c.criado >= 60 and (malha_pronta(c) or frame - c.criado >= 300) then
            c.conferido = true
            local info = ler_malha(c.mesh)
            L("conferir " .. c.n .. " " .. tostring(c.m) .. " -> " .. info)
            local okj, tem_junta = pcall(function() return c.mesh:call("get_HasJoint") end)
            local okl, lods = pcall(function() return c.mesh:call("get_LodCount") end)
            if c.n == "body" and okj and okl and tem_junta == false and lods == 0 then
                falhou[montado_para] = true
                msg, msg_cor = (POR_ID[montado_para].nome .. (coop_idioma == "en" and " didn't load in this game. Switched back to Leon." or " nao carregou neste jogo. Voltei para o Leon.")), 0xFF5A5AE6
                escolhido = "leon"
                return
            end
        end
    end
end

function coop_troca_escolher(id)
    if not POR_ID[id] then return end
    escolhido = id
    msg = nil
    falhou[id] = nil -- v75: clicar de novo tenta de novo (antes ficava marcado com (x) ate dar Reset scripts)
    pcall(json.dump_file, "coop/troca.json", { id = id })
end
function coop_troca_atual() return POR_ID[escolhido].nome end

-- o parceiro recebe o nome do personagem para a placa
coop_extras = coop_extras or {}
coop_extras.pc = function()
    if not jogador_leon and jogador_nome then return jogador_nome end -- v72: na parte da Ashley a placa diz Ashley
    return POR_ID[escolhido].nome
end

re.on_frame(function()
    frame = frame + 1
    if estado_sujo and frame % 30 == 0 then gravar_estado() end
    if frame % 10 ~= 0 then return end
    local ok, e = pcall(function()
        -- placa: personagem do parceiro
        if frame % 30 == 0 then
            local r = coop_ler_remoto and coop_ler_remoto()
            if r and type(r.pc) == "string" and #r.pc > 0 then coop_placa_personagem = r.pc:sub(1, 12) else coop_placa_personagem = "Leon" end
        end
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local ctx = cm and cm:call("getPlayerContextRef")
        local corpo = ctx and ctx:call("get_BodyGameObject")
        if not corpo then return end
        local pasta = corpo:call("get_Folder")
        local tr = corpo:call("get_Transform")
        local ce, pe = corpo:get_address(), pasta and pasta:get_address()
        -- v72: outro personagem do jogo (parte da Ashley): a troca fica parada e nao mexe nas pecas dele
        local kind = nil
        pcall(function() kind = ctx:call("get_KindID") end)
        jogador_leon = (kind == nil or kind == LEON_KIND)
        jogador_nome = NOME_DO_JOGADOR[kind]
        if not jogador_leon then
            if ce ~= corpo_end or pe ~= pasta_end then
                criadas, montado_para, corpo_novo, ref_go, escala = {}, nil, nil, nil, nil
                corpo_end, pasta_end = ce, pe
            end
            coop_extras.jp, coop_extras.jr = nil, nil
            devolver_pecas_do_jogo(tr)
            return
        end
        if pendente then
            limpar_extras(tr)
            restaurar_pendente(tr)
        end
        if ce ~= corpo_end then escondidas, itens_base = {}, {}; salvar_estado() end
        if ce ~= corpo_end or pe ~= pasta_end then
            -- corpo novo ou area nova: esquece o que foi criado (sem mexer) e monta de novo
            criadas, montado_para, corpo_novo, ref_go, escala = {}, nil, nil, nil, nil
            corpo_end, pasta_end = ce, pe
        end
        -- liga a lista de pecas a mais e as juntas do corpo novo no pacote do parceiro
        if pecas_visiveis and pecas_visiveis ~= meu_pv then pv_original = pecas_visiveis; pecas_visiveis = meu_pv end
        local pronto = montado_para and corpo_novo and corpo_novo.pares and escala
        coop_extras.jp = pronto and jp_novo or nil
        coop_extras.jr = pronto and jr_novo or nil
        if escolhido == "leon" or falhou[escolhido] then
            criadas, montado_para, corpo_novo = {}, nil, nil
            limpar_extras(tr)
            mostrar_leon(tr)
            soltar_itens(tr)
            if escolhido == "leon" then garantir_leon_visivel(tr, ce) end
            return
        end
        if montado_para ~= escolhido then
            soltar_itens(tr)
            criadas, montado_para, corpo_novo, escala = {}, nil, nil, nil
            montar(POR_ID[escolhido], corpo, pasta)
            -- v75: de um personagem para outro, o Leon aparece enquanto o novo carrega (nunca fica invisivel)
            mostrar_leon(tr)
        end
        limpar_extras(tr)
        conferir()
        if coop_troca_mover_itens == false then soltar_itens(tr) end
        -- v75: o Leon so some quando o corpo novo ja apareceu (antes sumia na hora e ficava invisivel enquanto carregava)
        if not falhou[escolhido] and corpo_pronto() then esconder_leon(tr) end
        mapear(tr)
        calcular_escala(pasta)
    end)
    if not ok then L("erro: " .. tostring(e)) end
end)

-- desenhado dentro do F10 > Jogadores (o coop_menu.lua chama)
local function TR(pt, en) if coop_idioma == "en" then return en end return pt end local VERDE, CINZA = 0xFF66DD66, 0xFF8C8580
function coop_troca_menu()
    imgui.text_colored(TR("SEU PERSONAGEM", "YOUR CHARACTER"), CINZA)
    imgui.text_colored(TR("Agora: ", "Current: ") .. POR_ID[escolhido].nome, VERDE)
    if not jogador_leon then
        imgui.text_colored(TR("Voce nao esta com o Leon agora: a troca fica parada e volta sozinha quando o Leon voltar.",
            "You are not playing as Leon right now: the swap is paused and comes back with Leon."), CINZA)
    end
    for i, p in ipairs(PERS) do
        if i > 1 and (i - 1) % 4 ~= 0 then imgui.same_line() end
        local rotulo = p.nome .. (falhou[p.id] and " (x)" or "") .. "##troca"
        if imgui.button(rotulo, Vector2f.new(76, 26)) then coop_troca_escolher(p.id) end
    end
    imgui.text_colored(TR("So a aparencia muda. Voce se mexe como o Leon.", "Only the look changes. You still move like Leon."), CINZA)
    if msg then imgui.text_colored(msg, msg_cor or CINZA) end
    if montado_para then
        local m1, v1 = imgui.checkbox(TR("Mover armas para o corpo novo", "Move weapons to the new body") .. "##mover", coop_troca_mover_itens ~= false)
        if m1 then coop_troca_mover_itens = v1 end
    end
    -- v77: bracos iguais aos do Leon e abrir os bracos (por personagem)
    if montado_para then
        local m2, v2 = imgui.checkbox(TR("Bracos e maos na pose do Leon (arma encaixa na mao)", "Arms and hands in Leon's pose (weapon fits the hand)") .. "##bracoleon", troca_op.braco_leon)
        if m2 then troca_op.braco_leon = v2; salvar_troca_op() end
        local ab = tonumber(troca_op.abrir[montado_para]) or 0
        local m3, v3 = imgui.slider_float(TR("Abrir os bracos (graus)", "Open the arms (degrees)") .. "##abrir", ab, 0.0, 25.0)
        if m3 then troca_op.abrir[montado_para] = math.floor(v3 + 0.5); salvar_troca_op() end
        local m4, v4 = imgui.checkbox(TR("Mao de apoio segura a arma (armas de duas maos)", "Support hand holds the weapon (two-handed weapons)") .. "##apoio", troca_op.apoio ~= false)
        if m4 then troca_op.apoio = v4; salvar_troca_op() end
    end
    -- v77: ajuste da arma na mao do personagem escolhido
    if montado_para and coop_troca_mover_itens ~= false then
        imgui.text_colored(TR("Arma na mao (cm): mexa ate o cabo ficar na palma", "Weapon in hand (cm): move until the grip sits in the palm"), CINZA)
        local a = ajuste_mao[montado_para] or { 0, 0, 0 }
        local mudou = false
        for i, eixo in ipairs({ "X", "Y", "Z" }) do
            local m, v = imgui.slider_float(eixo .. "##ajmao" .. i, tonumber(a[i]) or 0, -10.0, 10.0)
            if m then a[i] = math.floor(v * 10 + 0.5) / 10; mudou = true end
        end
        if imgui.button(TR("Zerar", "Reset") .. "##ajmao0") then a = { 0, 0, 0 }; mudou = true end
        if mudou then
            ajuste_mao[montado_para] = a
            pcall(json.dump_file, "coop/troca_ajuste.json", ajuste_mao)
        end
    end
    -- v74: opcoes das vozes (ficam no coop_som.lua)
    if coop_vozes_menu then imgui.spacing(); pcall(coop_vozes_menu) end
end

-- ao reiniciar os scripts: tira o personagem novo e devolve o Leon como era
re.on_script_reset(function()
    pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local corpo = cm:call("getPlayerContextRef"):call("get_BodyGameObject")
        if not corpo or corpo:get_address() ~= corpo_end then return end
        if not jogador_leon then return end -- v72: corpo da Ashley: nada da troca para desfazer
        local tr = corpo:call("get_Transform")
        criadas = {}
        limpar_extras(tr)
        mostrar_leon(tr)
        soltar_itens(tr)
    end)
    pcall(gravar_estado)
end)
