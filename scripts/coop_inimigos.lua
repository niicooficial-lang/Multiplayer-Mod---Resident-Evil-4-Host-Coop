-- RE4 Coop v29: inimigos iguais nos dois jogos (vida, posicao, acoes e morte).
-- Cada inimigo tem um codigo fixo (SpawnerID) igual nos dois PCs.
-- Um dos dois "controla" cada inimigo: quem esta mais perto, ou quem acertou ele por ultimo.
-- Quem controla manda posicao, direcao e a animacao que esta tocando; o outro jogo segue.
local frame, txt = 0, "inimigos: 0"
local por_id = {}        -- codigo -> contexto do inimigo (deste quadro)
local S = {}             -- estado de cada inimigo por codigo
local lista_envio = {}
local parceiro_pos = nil
local meus, dele, danos, caidos, sumiram = 0, 0, 0, 0, 0
local ping_txt, ping_cor = nil, 0xFFFFFFFF
local mortes_log = {}
local todos_ctx, repetidos, mortos_por_lugar = {}, {}, {}
local eu_pos = nil
-- v39: queda de morte aprendida por tipo de inimigo (coop/quedas.json). Cada vez que um inimigo de um tipo novo
-- morre de verdade aqui, o script guarda a animacao de queda dele e passa a usar ela quando o parceiro matar um igual.
local quedas = {}
pcall(function()
    local q = json.load_file("coop/quedas.json")
    if q then quedas = q end
end)
local function tipo_de(s, c)
    if not s.tipo then pcall(function() s.tipo = c:get_type_definition():get_name() end) end
    return s.tipo or "?"
end
-- v65: grupos de animacao que sao morte. 3 = queda, 1002 = morte de verdade do jogo (corpo mole no chao).
-- Antes o script nao conhecia o 1002: quando o jogo do outro PC fazia a morte de verdade,
-- o script achava que a IA tinha voltado a andar e forcava a queda 3/10 de novo a cada 10 quadros por 5 s
-- (o corpo ficava pulando entre as duas, atravessando o chao e as paredes).
local function banco_morte(b, aq) return b == 3 or b == 1002 or (aq ~= nil and b == aq[1]) end
local function morte_processada(c)
    local ok, v = pcall(function() return c:call("get_IsProcessedCharacterOnDead") end)
    return ok and v == true
end

-- v52: chefes. Luta de chefe tem fases e cutscenes, entao o script so divide a VIDA:
-- nao puxa posicao, nao troca animacao e nao forca a queda. Cada jogo cuida do resto.
-- Chefe = vida maxima a partir de CHEFE_VIDA, ou tipo na lista coop/chefes.json (a lista cresce sozinha).
local CHEFE_VIDA = 4000
local chefes = {}
pcall(function() local c = json.load_file("coop/chefes.json"); if c then chefes = c end end)
local tipos_vistos, tipos_mudou = {}, false
pcall(function() local t = json.load_file("coop/tipos.json"); if t then tipos_vistos = t end end)
local function vida_max(hp)
    for _, m in ipairs({ "get_DefaultHitPoint", "get_MaxHitPoint", "get_MaximumHitPoint" }) do
        local ok, v = pcall(function() return hp:call(m) end)
        if ok and type(v) == "number" and v > 0 then return v end
    end
end
-- v52b: a vida sozinha nao separa chefe de mini-chefe (Dr. Salvador 10000, Mendez 11000, Regenerador 30000).
-- Entao o modo chefe e um botao no F10 (Opcoes): voce liga na luta de chefe e desliga depois.
-- Com ele ligado, inimigo com vida maxima a partir de 5000 vira chefe (Krauser fase 1 tem 5500).
CHEFE_VIDA = 5000
coop_modo_chefe = coop_modo_chefe or false
local function eh_chefe(s, c, hp, v)
    if not s.tipo_chefe then
        -- tipo + especie (KindID): anotado para eu montar a lista fixa depois
        local tipo = tipo_de(s, c)
        pcall(function() tipo = tipo .. "/" .. tostring(c:call("get_KindID")) end)
        s.mx = (hp and vida_max(hp)) or v or 0
        s.tipo_chefe = tipo
        if tipo ~= "?" and not tipos_vistos[tipo] then tipos_vistos[tipo] = s.mx; tipos_mudou = true end
    end
    -- na lista coop/chefes.json (escrita a mao): true = sempre chefe, false = nunca chefe
    local l = chefes[s.tipo_chefe]
    s.chefe = (l == true) or (l ~= false and coop_modo_chefe and s.mx >= CHEFE_VIDA)
    if s.chefe then s.queda_ok, s.reforcou = true, true end
    return s.chefe
end

-- opcoes (menu do REFramework, tecla Insert > Script Generated UI)
local cfg = { acoes = true, vida = true, sumir = false }
pcall(function()
    local c = json.load_file("coop/opcoes.json")
    if c then for k, v in pairs(c) do if cfg[k] ~= nil then cfg[k] = v end end end
end)

-- v72: bichos que ficam FORA do co-op (cada jogo cuida do seu, sem mandar nem receber nada).
-- Cobra (Ch8g2z0, KindID 81107): quando um matava e o outro tentava matar, o jogo do outro ficava
-- tocando o som dela sem parar. Agora a cobra de cada um e so dele.
local FORA_DO_COOP = { [81107] = true }
local function fora_do_coop(c)
    local ok, k = pcall(function() return c:call("get_KindID") end)
    return ok and k ~= nil and FORA_DO_COOP[k] == true
end

local function r3(n) return math.floor(n * 1000 + 0.5) / 1000 end
local function st(id) local s = S[id]; if not s then s = {}; S[id] = s end; return s end

local function codigo(c)
    local id = c:call("get_SpawnerID")
    if not id then return nil end
    local ok, s = pcall(function() return id:call("ToString()") end)
    return ok and s or nil
end

local function corpo_tr(c)
    local go = c:call("get_BodyGameObject")
    return go and go:call("get_Transform")
end

-- morte (v30): so zera a vida, igual ao teste do F8, que derrubou o aldeao.
-- O "sem dano" (NoDamage) e o comando "dead" das versoes antigas impediam o jogo de processar a queda.
local T_HIT = sdk.typeof("chainsaw.HitController")
-- v31: depois de zerar a vida, pede ao controle de dano do inimigo para conferir a morte (checkKill),
-- que foi o que o teste do F8 fez quando o aldeao caiu
local function conferir_morte(c)
    pcall(function()
        local go = c:call("get_BodyGameObject")
        local hit = go and go:call("getComponent(System.Type)", T_HIT)
        if hit then hit:call("checkKill", 0) end
    end)
end
local function matar(s, c, hp)
    if s.matou or not hp then return end
    s.matou = true
    pcall(function() hp:call("set_CurrentHitPoint", 0) end)
    conferir_morte(c)
end

-- v69: inimigo grande (chefe, El Gigante, vida maxima a partir de 5000) morto pelo parceiro.
-- So zerar a vida nao faz o jogo terminar a luta (El Gigante ficava caido "vivo", com a musica tocando).
-- Agora o script da um golpe igual a um tiro de verdade: copia o ultimo tiro de verdade que acertou esse
-- inimigo (ou qualquer tiro, se ele nunca levou um aqui) e manda para o controle de dano dele, com dano
-- maior que a vida que sobra. Assim a morte passa pelo caminho normal do jogo.
local GRANDE = 5000
local modelo_por_go, modelo_geral = {}, nil
local function copiar_dano(info)
    local novo = sdk.create_instance("chainsaw.HitController.DamageInfo")
    if not novo then return nil end
    novo = novo:add_ref()
    novo:call("copy(chainsaw.HitController.DamageInfo)", info)
    if (novo:call("get_Damage") or 0) <= 0 then return nil end
    return novo
end
pcall(function()
    local m = sdk.find_type_definition("chainsaw.HitController"):get_method("callbackDamageHit(chainsaw.HitController.DamageInfo)")
    sdk.hook(m, function(args)
        pcall(function()
            local hc = sdk.to_managed_object(args[2])
            local go = hc and hc:call("get_GameObject")
            local addr = go and go:get_address()
            if not addr then return end
            -- so guarda tiro em corpo de inimigo grande (lista montada no on_frame) ou o primeiro tiro qualquer
            if coop_inimigos_grandes and coop_inimigos_grandes[addr] then
                local novo = copiar_dano(sdk.to_managed_object(args[3]))
                if novo then modelo_por_go[addr] = novo; modelo_geral = novo end
            elseif not modelo_geral then
                modelo_geral = copiar_dano(sdk.to_managed_object(args[3]))
            end
        end)
    end, function(r) return r end)
end)
local golpes_log = {}
local function golpear(s, c, hp)
    local ok, motivo = pcall(function()
        local go = c:call("get_BodyGameObject")
        local hit = go and go:call("getComponent(System.Type)", T_HIT)
        if not hit then error("sem controle de dano") end
        local base = modelo_por_go[go:get_address()] or modelo_geral
        if not base then
            local dc = hit:call("get_DamageCalcInfo")
            if dc and (dc:call("get_Damage") or 0) > 0 then base = dc end
        end
        if not base then error("sem modelo de tiro") end
        local atual = hp:call("get_CurrentHitPoint") or 0
        if atual <= 0 then pcall(function() hp:call("set_CurrentHitPoint", 1) end); atual = 1 end
        local info = sdk.create_instance("chainsaw.HitController.DamageInfo"):add_ref()
        info:call("copy(chainsaw.HitController.DamageInfo)", base)
        pcall(function() info:call("set_Damage", math.max(info:call("get_Damage") or 0, atual + 100)) end)
        pcall(function() info:call("set_IsKill", true) end)
        pcall(function() info:set_field("<DamageGameObject>k__BackingField", go) end)
        hit:call("callbackDamageHit(chainsaw.HitController.DamageInfo)", info)
    end)
    golpes_log[#golpes_log + 1] = string.format("%s %s golpe: %s  vida depois=%s", os.date("%H:%M:%S"), tostring(s.tipo_chefe),
        ok and "ok" or tostring(motivo), tostring(hp:call("get_CurrentHitPoint")))
    if #golpes_log > 50 then table.remove(golpes_log, 1) end
    pcall(function() json.dump_file("coop/golpes_log.json", golpes_log) end)
    return ok
end
-- morte do parceiro: inimigo grande leva o golpe (ate 3 vezes, a cada 3 s, ate o jogo processar a morte);
-- os outros continuam como antes (zera a vida). As tentativas ficam fora de S, porque o golpe sobe a vida
-- para 1 por um instante e o on_frame zera o estado de quem "voltou a viver".
local G = {}
local function morte_do_parceiro(id, s, c, hp)
    if (s.mx or 0) >= GRANDE or s.chefe then
        s.queda_ok, s.reforcou, s.grande_morto = true, true, true -- nada de queda forcada nem sobe-e-desce da vida
        if c:call("get_IsProcessedCharacterOnDead") then return end
        local g = G[id]
        if not g or (g.t and os.clock() - g.t > 120) then g = { n = 0 }; G[id] = g end
        if g.n >= 3 then
            if not g.desistiu then g.desistiu = true; matar(s, c, hp) end
            return
        end
        if g.t and os.clock() - g.t < 3 then return end
        g.n, g.t = g.n + 1, os.clock()
        golpear(s, c, hp)
        return
    end
    matar(s, c, hp)
end
function coop_inimigos_golpe_teste(id) -- para teste: golpeia o inimigo com esse codigo
    local c = por_id[id]
    if not c then return "nao achei " .. tostring(id) end
    golpear(st(id), c, c:call("get_HitPoint"))
    return tostring(golpes_log[#golpes_log])
end
function coop_inimigos_lista_grandes() -- para teste
    local r = {}
    for id, c in pairs(por_id) do
        local s = S[id]
        if s and (s.mx or 0) >= GRANDE then
            local h = c:call("get_HitPoint")
            r[#r + 1] = string.format("%s %s vida %s/%s morte=%s modelo=%s", id, tostring(s.tipo_chefe), tostring(h:call("get_CurrentHitPoint")), tostring(s.mx),
                tostring(c:call("get_IsProcessedCharacterOnDead")), tostring(modelo_por_go[c:call("get_BodyGameObject"):get_address()] ~= nil or (modelo_geral ~= nil and "geral")))
        end
    end
    return r
end

-- animacao (camada 0 do componente de animacao do corpo); pega de novo se o corpo recarregar
local T_MOT = sdk.typeof("via.motion.Motion")
local function camada(s, c)
    local go = c:call("get_BodyGameObject")
    local addr = go and go:get_address()
    if not addr then return nil end
    if s.lay_addr ~= addr then
        s.lay_addr, s.lay = addr, false
        pcall(function()
            local mot = go:call("getComponent(System.Type)", T_MOT)
            local lay = mot and mot:call("getLayer", 0)
            if lay then s.lay = lay:add_ref(); s.mot = mot:add_ref() end
        end)
    end
    return s.lay or nil
end

-- v33: so troca para uma animacao que esse inimigo tem de verdade (trocar para uma que nao existe derruba o jogo)
local ASSINATURA = "changeMotion(System.UInt32, System.UInt32, System.Single, System.Single, via.motion.InterpolationMode, via.motion.InterpolationCurve)"
local function trocar(s, lay, b, m, f, interp)
    if not (s.mot and b and m) then return false end
    s.tem = s.tem or {}
    local k = b .. "/" .. m
    if s.tem[k] == nil then
        local ok, sim = pcall(function() return s.mot:call("hasMotion(System.UInt32, System.UInt32)", b, m) end)
        s.tem[k] = (ok and sim == true)
    end
    if not s.tem[k] then return false end
    return pcall(function() lay:call(ASSINATURA, b, m, f, interp, 2, 0) end)
end

-- posicao.lua chama esta funcao para colocar os inimigos no pacote
function coop_lista_inimigos() return lista_envio end
-- para o modo de teste (coop_teste.lua): finge pacotes do parceiro
function coop_estado() return S, por_id end

local function nlerp(q, x, y, z, w, t)
    if q.x * x + q.y * y + q.z * z + q.w * w < 0 then x, y, z, w = -x, -y, -z, -w end
    local a, b = q.x + (x - q.x) * t, q.y + (y - q.y) * t
    local c, d = q.z + (z - q.z) * t, q.w + (w - q.w) * t
    local n = math.sqrt(a * a + b * b + c * c + d * d)
    if n < 1e-6 then return q end
    q.x, q.y, q.z, q.w = a / n, b / n, c / n, d / n
    return q
end

-- dados que chegaram do parceiro
local function processar_remoto(r)
    if not r or not r.e then return end
    if r.x then parceiro_pos = { r.x, r.y, r.z } end
    local agora = os.clock()
    local ids_dele = {}
    for _, it in ipairs(r.e) do if it.id then ids_dele[it.id] = true end end
    for _, it in ipairs(r.e) do
        local id = it.id
        local c = id and por_id[id]
        -- v44: morte que nao achou o inimigo certo pelo codigo (codigo diferente nos dois PCs, ou repetido):
        -- procura o inimigo vivo mais perto do lugar onde ele morreu, so entre os que o parceiro nao conhece
        if it.hp and it.hp <= 0 and it.x then
            local chave = string.format("%s|%d|%d", tostring(id), math.floor(it.x), math.floor(it.z))
            local function d2(cc)
                local p = cc:call("get_Position")
                return p and ((p.x - it.x) ^ 2 + (p.y - it.y) ^ 2 + (p.z - it.z) ^ 2) or 1e9
            end
            local errado = (not c) or d2(c) > 16
            if errado and not mortos_por_lugar[chave] then
                local melhor, md = nil, 12.25 -- ate 3,5 m
                for _, cc in ipairs(todos_ctx) do
                    local idc = codigo(cc)
                    local h = cc:call("get_HitPoint")
                    local vv = h and h:call("get_CurrentHitPoint")
                    if vv and vv > 0 and (not ids_dele[idc] or repetidos[idc]) then
                        local d = d2(cc)
                        if d < md then melhor, md = cc, d end
                    end
                end
                if melhor then
                    mortos_por_lugar[chave] = true
                    local sm = st(codigo(melhor))
                    matar(sm, melhor, melhor:call("get_HitPoint"))
                    sm.morte_parceiro = sm.morte_parceiro or frame
                    sm.morto_remoto = sm.morto_remoto or frame
                    log_lugar = (log_lugar or 0) + 1
                end
            end
        end
        if c then
            local s = st(id)
            -- o parceiro acertou esse inimigo: ele passa a controlar (a nao ser que eu tambem tenha acabado de acertar)
            if it.c and not (s.claim_ate and frame < s.claim_ate) then
                s.dono, s.trava = "ele", frame + 300
            end
            -- vida: aplica o dano que o parceiro deu
            local hp = c:call("get_HitPoint")
            local atual = hp and hp:call("get_CurrentHitPoint")
            if atual and it.hp and atual > 0 and it.hp < atual then
                if it.hp <= 0 then
                    morte_do_parceiro(id, s, c, hp)
                    s.morte_parceiro = s.morte_parceiro or frame
                else
                    if not pcall(function() hp:call("addDamage", atual - it.hp) end) then
                        pcall(function() hp:call("set_CurrentHitPoint", it.hp) end)
                    end
                end
                s.ultimo_hp = math.max(it.hp, 0)
                danos = danos + 1
            elseif it.hp and it.hp <= 0 and atual and atual <= 0 and not c:call("get_IsProcessedCharacterOnDead") then
                morte_do_parceiro(id, s, c, hp)
            end
            if it.hp and it.hp <= 0 then
                s.morto_remoto = s.morto_remoto or frame
                s.morto_em = s.morto_em or frame
            end
            -- animacao de quem controla
            if it.m then
                local an = s.anim
                if an and an[1] == it.m[1] and an[2] == it.m[2] then
                    an[3], an.t = it.m[3], agora
                else
                    s.anim = { it.m[1], it.m[2], it.m[3], t = agora, nova = true }
                end
            end
            -- posicao e direcao de quem controla
            if it.d and s.dono ~= "eu" then
                local a = s.alvo
                -- velocidade estimada entre dois pacotes, para prever onde ele esta entre um pacote e outro
                if a and a.t and (it.x ~= a[1] or it.z ~= a[3]) then
                    local dt = agora - a.t
                    if dt > 0.01 and dt < 0.5 then
                        -- v48: so preve o movimento no chao; prever subida/descida jogava inimigo no teto
                        local vx, vy, vz = (it.x - a[1]) / dt, 0, (it.z - a[3]) / dt
                        if math.sqrt(vx * vx + vz * vz) > 6 then vx, vy, vz = 0, 0, 0 end
                        local o = s.vel or { 0, 0, 0 }
                        s.vel = { o[1] + (vx - o[1]) * 0.5, o[2] + (vy - o[2]) * 0.5, o[3] + (vz - o[3]) * 0.5 }
                    end
                    s.alvo = { it.x, it.y, it.z, it.q, t = agora }
                elseif not a then
                    s.alvo = { it.x, it.y, it.z, it.q, t = agora }
                else
                    -- parado: zera a velocidade e renova o tempo
                    a[4], a.t = it.q, agora
                    s.vel = nil
                end
            end
        end
    end
end

function coop_teste_remoto(r) processar_remoto(r) end

local seq_processado, mortes_mudou = -1, false
re.on_frame(function()
    frame = frame + 1
    local ok, e = pcall(function()
        local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
        local lista = cm and cm:call("get_EnemyContextList")
        if not lista then return end
        -- v53: antes abria o remote.json todo quadro e reprocessava o mesmo pacote varias vezes
        -- (o que zerava a previsao de movimento dos inimigos entre um pacote e outro).
        -- Agora usa o pacote que o posicao.lua ja leu e so processa quando chega um pacote novo.
        if coop_ler_remoto then
            local r = coop_ler_remoto()
            if coop_remoto_seq ~= seq_processado then seq_processado = coop_remoto_seq; processar_remoto(r) end
        else
            processar_remoto(json.load_file("coop/remote.json"))
        end
        local ctxp = cm:call("getPlayerContextRef")
        local eu = ctxp and ctxp:call("get_Position")
        eu_pos = eu and { eu.x, eu.y, eu.z } or nil
        local n = lista:call("get_Count")
        local envio, vivos = {}, 0
        meus, dele = 0, 0
        por_id = {}
        local novos_ctx, novos_rep = {}, {}
        local grandes_novo = {}
        for i = 0, n - 1 do
            local c = lista:call("get_Item", i)
            if c and fora_do_coop(c) then c = nil end -- v72: cobra fica fora do co-op
            local id = c and codigo(c)
            local hp = c and c:call("get_HitPoint")
            local v = hp and hp:call("get_CurrentHitPoint")
            if id and v then
                if por_id[id] then novos_rep[id] = true end
                novos_ctx[#novos_ctx + 1] = c
                todos_ctx, repetidos = novos_ctx, novos_rep
                por_id[id] = c
                local s = st(id)
                -- o jogo reaproveitou o codigo para um inimigo novo, vivo: comeca do zero
                if v > 0 and s.morto_em then s = {}; S[id] = s end
                eh_chefe(s, c, hp, v)
                -- v69: corpos dos inimigos grandes, para o gancho do tiro guardar o modelo de golpe deles
                if (s.mx or 0) >= GRANDE then pcall(function() grandes_novo[c:call("get_BodyGameObject"):get_address()] = true end) end
                -- voce tirou vida dele (nao veio do parceiro): voce passa a controlar
                if s.ultimo_hp and v < s.ultimo_hp then
                    s.dono, s.trava, s.claim_ate = "eu", frame + 300, frame + 30
                end
                s.ultimo_hp = v
                if v <= 0 and not s.morto_em then s.morto_em = frame end
                -- vida zerada mas ainda andando: manda o jogo processar a morte
                -- so mexe se ele nao estiver tocando uma animacao de morte (grupo 3); se ja estiver caindo, deixa
                local caindo_ja = false
                if v <= 0 and frame - s.morto_em > 10 and not s.reforcou then
                    local lay = camada(s, c)
                    local aq = quedas[tipo_de(s, c)]
                    if lay then pcall(function()
                        local bk = lay:call("get_MotionBankID")
                        caindo_ja = banco_morte(bk, aq)
                    end) end
                    if caindo_ja then s.reforcou = true end
                end
                if v <= 0 and frame - s.morto_em > 10 and not s.reforcou and not caindo_ja and not G[id] and (s.mx or 0) < GRANDE
                    and not c:call("get_IsProcessedCharacterOnDead") then
                    -- a vida ja esta em zero e nada mudou: sobe para 1 e volta a 0, para o jogo perceber a morte
                    s.reforcou, s.matou = true, true
                    pcall(function() hp:call("set_CurrentHitPoint", 1) end)
                    pcall(function() hp:call("set_CurrentHitPoint", 0) end)
                    conferir_morte(c)
                    s.morto_remoto = s.morto_remoto or frame
                    -- v32: e toca a queda, para nao ficar um morto de pe
                    s.morte_parceiro = s.morte_parceiro or frame
                end
                -- v31: anota a animacao de cada inimigo nos primeiros 2 s depois da morte (coop/mortes.json)
                if s.morto_em then
                    local dq = frame - s.morto_em
                    if dq == 0 or dq == 5 or dq == 15 or dq == 30 or dq == 60 or dq == 120 then
                        local lay = camada(s, c)
                        local b, m, f = "?", "?", "?"
                        if lay then pcall(function() b, m, f = lay:call("get_MotionBankID"), lay:call("get_MotionID"), r3(lay:call("get_Frame")) end) end
                        local tipo = tipo_de(s, c)
                        -- morte de verdade aqui (nao foi o parceiro nem o script): aprende a queda desse tipo
                        if dq == 15 and not s.morte_parceiro and not s.matou and type(b) == "number" and type(m) == "number"
                            and b ~= 0 and not quedas[tipo] and tipo ~= "?" then
                            quedas[tipo] = { b, m }
                            pcall(function() json.dump_file("coop/quedas.json", quedas) end)
                        end
                        mortes_log[#mortes_log + 1] = string.format("%s %s +%d dono=%s anim=%s/%s quadro=%s", id:sub(1, 8), tipo, dq, tostring(s.dono), tostring(b), tostring(m), tostring(f))
                        if #mortes_log > 300 then table.remove(mortes_log, 1) end
                        -- v53: grava o registro de mortes de vez em quando, nao a cada linha (gravava 6 vezes por morte no meio do tiroteio)
                        mortes_mudou = true
                    end
                end
                local pe = c:call("get_Position")
                -- v47: colado no Leon (agarrao, ataque de perto): o jogo daqui manda nele, o script nao mexe
                s.colado = (eu and pe and (pe.x - eu.x) ^ 2 + (pe.y - eu.y) ^ 2 + (pe.z - eu.z) ^ 2 < 2.56) or false
                if s.colado and v > 0 then s.dono = "eu" end
                -- dono por distancia (quando ninguem acertou ele agora ha pouco)
                if eu and pe and v > 0 and (not s.trava or frame > s.trava) then
                    local dl = math.sqrt((pe.x - eu.x) ^ 2 + (pe.y - eu.y) ^ 2 + (pe.z - eu.z) ^ 2)
                    local dr = parceiro_pos and math.sqrt((pe.x - parceiro_pos[1]) ^ 2 + (pe.y - parceiro_pos[2]) ^ 2 + (pe.z - parceiro_pos[3]) ^ 2) or 1e9
                    if not s.dono then s.dono = (dl <= dr) and "eu" or "ele"
                    elseif s.dono == "eu" and dr + 3 < dl then s.dono = "ele"
                    elseif s.dono == "ele" and dl + 3 < dr then s.dono = "eu" end
                end
                if not s.dono then s.dono = "eu" end
                if v > 0 then if s.dono == "eu" then meus = meus + 1 else dele = dele + 1 end end
                local item = { id = id, hp = v }
                if s.claim_ate and frame < s.claim_ate then item.c = 1 end
                if s.dono == "eu" and pe and (v > 0 or frame - (s.morto_em or frame) < 300) then
                    local q = c:call("get_Rotation")
                    item.d, item.x, item.y, item.z = 1, r3(pe.x), r3(pe.y), r3(pe.z)
                    if q then item.q = { r3(q.x), r3(q.y), r3(q.z), r3(q.w) } end
                    -- v31: continua mandando a animacao por 3 s depois da morte, para o outro PC tocar a mesma queda
                    if v > 0 or frame - (s.morto_em or frame) < 180 then
                        local lay = camada(s, c)
                        if lay then pcall(function()
                            item.m = { lay:call("get_MotionBankID"), lay:call("get_MotionID"), r3(lay:call("get_Frame")) }
                        end) end
                    end
                end
                envio[#envio + 1] = item
                if v > 0 then
                    vivos = vivos + 1
                    if cfg.vida and pe then
                        local t = draw.world_to_screen(Vector3f.new(pe.x, pe.y + 1.9, pe.z))
                        if t and not coop_hud_limpo then draw.text(tostring(v), t.x - 10, t.y, s.dono == "eu" and 0xAA5555FF or 0xAAFFAA55) end
                    end
                end
            end
        end
        lista_envio = envio
        coop_inimigos_grandes = grandes_novo
        if mortes_mudou and (frame + 60) % 180 == 0 then
            mortes_mudou = false
            pcall(function() json.dump_file("coop/mortes.json", mortes_log) end)
        end
        if tipos_mudou and frame % 120 == 0 then
            tipos_mudou = false
            pcall(function() json.dump_file("coop/tipos.json", tipos_vistos) end)
        end
        -- reserva: morreu mas continua de pe depois de 1,5 s: tira do jogo para ninguem ver ele andando
        for id, s in pairs(S) do
            if s.morto_remoto and not s.resolvido and not s.chefe and frame - s.morto_remoto > 90 then
                local c = por_id[id]
                if c and not c:call("get_IsProcessedCharacterOnDead") then
                    if cfg.sumir then pcall(function() c:call("eliminate") end); sumiram = sumiram + 1 end
                elseif c then caidos = caidos + 1 end
                s.resolvido = true
            end
        end
        txt = string.format("inimigos: %d vivos  |  voce controla %d, parceiro %d  |  danos do parceiro %d  |  cairam %d  |  sumiram %d",
            vivos, meus, dele, danos, caidos, sumiram) .. (coop_modo_chefe and "  |  MODO CHEFE" or "")
    end)
    if not ok then txt = "inimigos erro: " .. tostring(e) end
    if not coop_hud_limpo then draw.text(txt, 20, 80, 0xFF5555FF) end
    -- ping (ida e volta ate o PC do parceiro), medido pelo exe
    if (frame + 4) % 15 == 0 then -- v53: desencontrado das outras tarefas periodicas
        local pj = json.load_file("coop/ping.json")
        if pj then
            local p = tonumber(pj.ping) or -1
            if p < 0 then
                ping_txt, ping_cor = "ping: sem conexao com o parceiro", 0xFF5555FF
            else
                ping_txt = string.format("ping: %d ms  (ultimo %d ms)", p, tonumber(pj.ult) or p)
                ping_cor = p < 60 and 0xFF55FF55 or (p < 120 and 0xFF55FFFF or 0xFF5555FF)
            end
        end
    end
    coop_ping_txt, coop_ping_cor = ping_txt, ping_cor
    if ping_txt and not coop_hud_limpo then draw.text(ping_txt, 20, 100, ping_cor) end
end)

-- inimigos que o parceiro controla: puxa posicao e direcao de leve, prevendo o movimento entre pacotes
local ultimo_t = nil
re.on_pre_application_entry("LateUpdateBehavior", function()
    pcall(function()
        local agora = os.clock()
        local dt = ultimo_t and (agora - ultimo_t) or 0.016
        ultimo_t = agora
        if dt <= 0 or dt > 0.1 then dt = 0.016 end
        local kpos = 1 - math.exp(-dt * 8)
        local krot = 1 - math.exp(-dt * 12)
        for id, s in pairs(S) do
            local c = por_id[id]
            local a = s.alvo
            -- morto aqui: deixa a animacao de morte do proprio jogo, sem mexer
            -- v65: codigo repetido (dois inimigos com o mesmo codigo aqui): nao sabe qual e o do parceiro, nao puxa
            -- (antes puxava o inimigo errado para o lugar do outro: sumia de um lado e aparecia dentro de parede)
            if c and s.dono == "ele" and a and a.t and not s.morto_em and not s.colado and not s.chefe and agora - a.t < 1.0
                and not repetidos[id] then
                local tr = corpo_tr(c)
                if tr then
                    local p = tr:call("get_Position")
                    local tx, ty, tz = a[1], a[2], a[3]
                    local v = s.vel
                    if v then
                        -- v48: preve no maximo 0,1 s, para nao passar o inimigo para o outro lado da parede
                        local e = math.min(agora - a.t, 0.1)
                        tx, tz = tx + v[1] * e, tz + v[3] * e
                    end
                    local dx, dy, dz = tx - p.x, ty - p.y, tz - p.z
                    local d2h = dx * dx + dz * dz
                    if d2h > 900 then
                        -- v65: mais de 30 m de diferenca nao e atraso de rede, e inimigo trocado: nao mexe
                    elseif d2h > 64 then
                        -- longe demais (mais de 8 m): pula direto para onde ele esta no outro PC
                        p.x, p.y, p.z = tx, ty, tz
                        tr:call("set_Position", p)
                    elseif d2h > 0.01 or math.abs(dy) > 1.5 then
                        local k = kpos
                        if d2h > 4 then k = math.min(1, kpos * 3) end
                        p.x, p.z = p.x + dx * k, p.z + dz * k
                        -- v48: a altura fica com o jogo daqui (chao, escada, gravidade);
                        -- so corrige devagar se a diferenca for grande, como andar de cima e de baixo
                        if math.abs(dy) > 1.5 then p.y = p.y + dy * k * 0.3 end
                        tr:call("set_Position", p)
                    end
                    local r = a[4]
                    if r then
                        local q = tr:call("get_Rotation")
                        local dot = math.abs(q.x * r[1] + q.y * r[2] + q.z * r[3] + q.w * r[4])
                        if dot < 0.999 then tr:call("set_Rotation", nlerp(q, r[1], r[2], r[3], r[4], krot)) end
                    end
                end
            end
        end
    end)
end)

-- acoes: o inimigo do parceiro toca a mesma animacao aqui. Troca so quando a animacao do parceiro muda,
-- e se a IA daqui trocar por outra, insiste no maximo a cada 10 quadros, para nao ficar trocando sem parar.
re.on_pre_application_entry("UpdateMotion", function()
    if not cfg.acoes then return end
    pcall(function()
        local agora = os.clock()
        for id, s in pairs(S) do
            local c = por_id[id]
            local an = s.anim
            -- v32: queda na hora quando o parceiro mata. O jogo daqui so percebe a morte 2 ou 3 s depois,
            -- entao o script toca uma animacao de queda (grupo 3, o das mortes) ate o jogo assumir.
            local qd = s.morte_parceiro and frame - s.morte_parceiro
            -- v47: inimigo colado no Leon (agarrando ou atacando de perto): nao forca a queda,
            -- porque trocar a animacao no meio do agarrao travou o Leon no chao. O jogo cuida da morte sozinho.
            if c and qd and qd < 300 and not s.queda_ok and not s.queda_ini and eu_pos then
                local pc = c:call("get_Position")
                if pc and (pc.x - eu_pos[1]) ^ 2 + (pc.y - eu_pos[2]) ^ 2 + (pc.z - eu_pos[3]) ^ 2 < 4.0 then
                    s.queda_ok = true
                end
            end
            if c and qd and qd < 300 and not s.queda_ok then
                local lay = camada(s, c)
                if lay then
                    local b, m = lay:call("get_MotionBankID"), lay:call("get_MotionID")
                    local aq = quedas[tipo_de(s, c)]
                    local proc = morte_processada(c)
                    local fresco = an and agora - an.t < 0.5 and (an[1] == 3 or (aq and an[1] == aq[1]))
                    local alvo_b, alvo_m = 3, 10
                    if fresco then alvo_b, alvo_m = an[1], an[2] end
                    if proc and (b == 1002 or not s.queda_ini) then
                        -- v65: o jogo daqui ja fez a morte de verdade: nao mexe mais na animacao
                        s.queda_ok = true
                    elseif not s.queda_ini then
                        s.queda_ini = frame
                        -- tenta a queda do parceiro, depois a aprendida desse tipo, depois as quedas comuns dos aldeoes
                        local opcoes = { { alvo_b, alvo_m } }
                        if aq then opcoes[#opcoes + 1] = { aq[1], aq[2] } end
                        for _, o in ipairs({ { 3, 10 }, { 3, 11 }, { 3, 0 }, { 3, 5 } }) do opcoes[#opcoes + 1] = o end
                        s.queda_mot = nil
                        for _, o in ipairs(opcoes) do
                            if trocar(s, lay, o[1], o[2], 0.0, 4.0) then s.queda_mot = o; break end
                        end
                        -- nenhuma queda serve para esse tipo de inimigo: deixa o jogo cuidar dele
                        if not s.queda_mot then s.queda_ok = true end
                    elseif b == 1002 and s.queda_mot[1] ~= 1002 then
                        -- v65: o jogo daqui comecou a morte de verdade (1002): deixa ele
                        s.queda_ok = true
                    elseif (b == 3 or b == s.queda_mot[1]) and m ~= s.queda_mot[2] and frame - s.queda_ini > 3 then
                        -- o jogo daqui assumiu com a queda dele: continua do ponto em que estava, sem cair de novo
                        pcall(function() lay:call("set_Frame", frame - s.queda_ini) end)
                        s.queda_ok = true
                    elseif b == s.queda_mot[1] and m == s.queda_mot[2] and frame - s.queda_ini > 10
                        and (lay:call("get_Frame") or 0) < frame - s.queda_ini - 15 then
                        -- o jogo daqui recomecou a mesma queda do zero: volta para o ponto em que estava
                        pcall(function() lay:call("set_Frame", frame - s.queda_ini) end)
                    elseif proc then
                        -- v65: morte ja processada aqui, com outra animacao do proprio jogo: nao insiste mais
                        s.queda_ok = true
                    elseif not banco_morte(b, aq) and b ~= s.queda_mot[1] and frame - (s.troca_em or -100) >= 10 then
                        -- a IA daqui tentou outra coisa: volta para a queda, no ponto certo
                        trocar(s, lay, s.queda_mot[1], s.queda_mot[2], frame - s.queda_ini, 4.0)
                        s.troca_em = frame
                    end
                end
            elseif c and s.dono == "ele" and an and not s.morto_em and not s.colado and not s.chefe and agora - an.t < 0.5 then
                local lay = camada(s, c)
                if lay then
                    local alvo = an[3] + math.min(agora - an.t, 0.25) * 60
                    local b, m = lay:call("get_MotionBankID"), lay:call("get_MotionID")
                    if b ~= an[1] or m ~= an[2] then
                        if an.nova or frame - (s.troca_em or -100) >= 10 then
                            trocar(s, lay, an[1], an[2], alvo, 4.0)
                            s.troca_em, an.nova = frame, false
                        end
                    elseif frame - (s.acerto_em or -100) >= 10 then
                        local f = lay:call("get_Frame")
                        if f and math.abs(f - alvo) > 6 then pcall(function() lay:call("set_Frame", alvo) end) end
                        s.acerto_em = frame
                    end
                end
            end
        end
    end)
end)

re.on_draw_ui(function()
    local en = coop_idioma == "en"; if imgui.tree_node(en and "RE4 Coop - Enemies" or "RE4 Coop - inimigos") then
        local mudou, v
        mudou, v = imgui.checkbox((en and "Sync enemy actions" or "Sincronizar acoes dos inimigos") .. "##acoes", cfg.acoes); if mudou then cfg.acoes = v; json.dump_file("coop/opcoes.json", cfg) end
        mudou, v = imgui.checkbox((en and "Show health above enemies" or "Mostrar vida em cima dos inimigos") .. "##vida", cfg.vida); if mudou then cfg.vida = v; json.dump_file("coop/opcoes.json", cfg) end
        mudou, v = imgui.checkbox((en and "Remove dead enemies that don't fall" or "Tirar do jogo inimigo morto que nao cair") .. "##sumir", cfg.sumir); if mudou then cfg.sumir = v; json.dump_file("coop/opcoes.json", cfg) end
        imgui.tree_pop()
    end
end)
