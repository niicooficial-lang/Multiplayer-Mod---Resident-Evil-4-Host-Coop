-- v58: puxar o parceiro travado para perto de voce.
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
-- F5 (ou F10 > Jogadores > Puxar parceiro): manda um pedido no pacote (campo pu).
-- No PC do parceiro, este mesmo script le o pedido e leva o Leon DELE para um ponto
-- do caminho por onde voce acabou de andar (chao que com certeza existe), 1 a 2 m atras de voce.
-- Quem foi puxado devolve "pa" no pacote, e voce ve na tela se ele recebeu.
-- "Ir ate o parceiro" (so no F10) faz o contrario, so no seu PC: leva o seu Leon ate ele.
local TECLA = 0x74 -- F5
local antes_tecla = false
local frame = 0
local caminho = {}          -- ultimos pontos por onde voce andou
local pedido = nil          -- { n, x, y, z, ate }
local ultimo_recebido = nil -- n do ultimo pedido do parceiro que ja foi atendido
local confirmado = nil      -- n do pedido que o parceiro avisou que recebeu
local aviso, aviso_ate, aviso_cor = nil, 0, 0xFF66DD66
local teleporte = nil       -- { x, y, z, quadros }
local log_linhas = {}

local function L(m)
    log_linhas[#log_linhas + 1] = os.date("%H:%M:%S") .. " " .. m
    if #log_linhas > 30 then table.remove(log_linhas, 1) end
    coop_log_gravar("coop/puxar_log.json", log_linhas)
end

local function TR(pt, en) if coop_idioma == "en" then return en end return pt end local function avisar(t, seg, cor)
    aviso, aviso_ate, aviso_cor = t, os.clock() + (seg or 3), cor or 0xFF66DD66
end

local function meu_corpo()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    local ctx = cm and cm:call("getPlayerContextRef")
    local corpo = ctx and ctx:call("get_BodyGameObject")
    return corpo, corpo and corpo:call("get_Transform")
end

local function dist2(a, b) return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 end

-- ponto do seu caminho de 1,2 m a 4 m atras de voce; sem isso, o seu proprio lugar
local function ponto_atras(p)
    for i = #caminho, 1, -1 do
        local c = caminho[i]
        local d = dist2(c, p)
        if d >= 1.2 * 1.2 and d <= 16 and math.abs(c.y - p.y) < 1.5 then return c end
    end
    return { x = p.x, y = p.y, z = p.z }
end

function coop_puxar_parceiro()
    local _, tr = meu_corpo()
    if not tr then avisar(TR("Puxar: seu Leon nao esta carregado", "Pull: your Leon isn't loaded"), 3, 0xFF5A5AE6); return end
    local p = tr:call("get_Position")
    local alvo = ponto_atras({ x = p.x, y = p.y, z = p.z })
    pedido = { n = (os.time() % 100000) * 100 + math.random(0, 99), x = alvo.x, y = alvo.y, z = alvo.z, ate = os.clock() + 2.5 }
    avisar(TR("Puxando o parceiro...", "Pulling your partner..."), 3)
    L(string.format("pedi puxar n=%d para %.2f %.2f %.2f", pedido.n, alvo.x, alvo.y, alvo.z))
end

local function teleportar(x, y, z, motivo)
    teleporte = { x = x, y = y, z = z, quadros = 0 }
    local _, tr = meu_corpo()
    local p = tr and tr:call("get_Position")
    L(string.format("%s: de %.2f %.2f %.2f para %.2f %.2f %.2f", motivo,
        p and p.x or 0, p and p.y or 0, p and p.z or 0, x, y, z))
end

function coop_ir_ate_parceiro()
    local r = coop_ler_remoto and coop_ler_remoto()
    -- correcao auditoria: x/y/z precisam ser numeros (Vector3f.new estouraria dentro do pcall do teleportar)
    if not (r and type(r.x) == "number" and type(r.y) == "number" and type(r.z) == "number") then
        avisar(TR("Ir ate o parceiro: sem dados dele", "Go to partner: no data from your partner"), 3, 0xFF5A5AE6); return
    end
    -- correcao auditoria (M5): visto_em so muda quando chega um pacote com t novo (posicao.lua);
    -- remote.json congelado ha 3 s = exe ou parceiro parados, teleportar para posicao velha errado
    if not (visto_em and os.clock() - visto_em < 3) then
        if visto_em then L(string.format("ir ate o parceiro: sem pacote novo ha %.1f s", os.clock() - visto_em)) end
        avisar(TR("Ir ate o parceiro: sem dados novos do parceiro", "Go to partner: no fresh partner data"), 3, 0xFF5A5AE6)
        return
    end
    teleportar(r.x, r.y, r.z, "fui ate o parceiro")
    avisar(TR("Indo ate o parceiro", "Going to your partner"), 3)
end

-- manda o pedido (pu) e a confirmacao (pa) junto com o pacote do posicao.lua
coop_extras = coop_extras or {}
coop_extras.pu = function()
    if pedido and os.clock() < pedido.ate then
        local function r3(v) return math.floor(v * 1000 + 0.5) / 1000 end
        return { pedido.n, r3(pedido.x), r3(pedido.y), r3(pedido.z) }
    end
    return nil
end
coop_extras.pa = function() return ultimo_recebido end

-- segura o Leon no ponto novo por alguns quadros (o jogo pode tentar devolver)
local function aplicar_teleporte()
    if not teleporte then return end
    local corpo, tr = meu_corpo()
    if not tr then teleporte = nil; return end
    local v = Vector3f.new(teleporte.x, teleporte.y, teleporte.z)
    pcall(function() tr:call("set_Position", v) end)
    pcall(function()
        local cc = corpo:call("getComponent(System.Type)", sdk.typeof("via.physics.CharacterController"))
        if cc then cc:call("warp") end
    end)
    teleporte.quadros = teleporte.quadros + 1
    if teleporte.quadros >= 10 then
        local p = tr:call("get_Position")
        L(string.format("depois do teleporte: %.2f %.2f %.2f (pedido %.2f %.2f %.2f)", p.x, p.y, p.z, teleporte.x, teleporte.y, teleporte.z))
        teleporte = nil
    end
end
re.on_pre_application_entry("LateUpdateBehavior", function() pcall(aplicar_teleporte) end)

re.on_frame(function()
    frame = frame + 1
    pcall(aplicar_teleporte)
    pcall(function()
        local agora = reframework:is_key_down(TECLA)
        if agora and not antes_tecla then coop_puxar_parceiro() end
        antes_tecla = agora

        local _, tr = meu_corpo()
        local p = tr and tr:call("get_Position")
        -- guarda o caminho a cada 10 quadros, um ponto a cada 0,4 m
        if p and frame % 10 == 0 then
            local u = caminho[#caminho]
            if not u or dist2(u, p) > 0.16 or math.abs(u.y - p.y) > 0.5 then
                caminho[#caminho + 1] = { x = p.x, y = p.y, z = p.z }
                if #caminho > 40 then table.remove(caminho, 1) end
            end
        end

        if frame % 2 == 0 then
            local r = coop_ler_remoto and coop_ler_remoto()
            -- o parceiro pediu para puxar voce
            if r and type(r.pu) == "table" and type(r.pu[1]) == "number" and r.pu[1] ~= ultimo_recebido then
                -- pu = { n, x, y, z }; correcao auditoria: TODOS os campos conferidos (coordenadas,
                -- altura e distancia) antes de qualquer escrita; pedido torto nao vira teleporte
                local n, x, y, z = r.pu[1], r.pu[2], r.pu[3], r.pu[4]
                local valido = type(x) == "number" and type(y) == "number" and type(z) == "number"
                    and p and math.abs(y - p.y) < 30 and dist2({ x = x, z = z }, p) < 400 * 400
                ultimo_recebido = n -- numero ja conferido: marca o pedido como atendido
                if valido then
                    teleportar(x, y, z, "parceiro me puxou n=" .. tostring(n))
                    caminho = {}
                    local nm = (type(r.nm) == "string" and r.nm:sub(1, 16)) or nil
                    local nome = (coop_nome_dele and #coop_nome_dele > 0 and coop_nome_dele) or nm or TR("O parceiro", "Your partner")
                    avisar(nome .. TR(" puxou voce para perto dele", " pulled you over to them"), 3)
                else
                    L("pedido de puxar ignorado (longe demais ou sem posicao)")
                end
            end
            -- o parceiro avisou que recebeu o seu pedido
            if pedido and r and r.pa == pedido.n and confirmado ~= pedido.n then
                confirmado = pedido.n
                avisar(TR("Parceiro puxado para perto de voce", "Partner pulled over to you"), 3)
                L("parceiro confirmou n=" .. tostring(pedido.n))
            end
            if pedido and confirmado ~= pedido.n and os.clock() > pedido.ate + 1.5 and not pedido.sem_resposta then
                pedido.sem_resposta = true
                avisar(TR("O parceiro nao respondeu. Ele precisa estar na v58 ou mais nova.", "Your partner didn't respond. They need v58 or newer."), 5, 0xFF66CCEE)
                L("sem resposta do parceiro n=" .. tostring(pedido.n))
            end
        end
    end)
    if aviso and os.clock() < aviso_ate then draw.text(aviso, 20, 370, aviso_cor) end
end)
