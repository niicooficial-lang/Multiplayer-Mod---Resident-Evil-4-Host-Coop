-- coop_placa.lua (v56): placa com o nome do parceiro acima da cabeca.
-- Nome do jogador em branco forte, nome do personagem em lilas, linha fina lilas embaixo
-- que some nas pontas, e uma faixa escura bem leve atras para ler em qualquer fundo.
-- O posicao.lua chama coop_desenhar_placa(x, y, dist) com o ponto da cabeca na tela.
-- Fontes: reframework\fonts\coop_placa_b.ttf e coop_placa_sb.ttf (o RE4Coop.exe copia
-- a Segoe UI do Windows). Se faltarem, o REFramework usa a fonte padrao.

coop_placa_personagem = coop_placa_personagem or "Leon"

local fonte_nome = imgui.load_font("coop_placa_b.ttf", 22)
local fonte_pers = imgui.load_font("coop_placa_sb.ttf", 19)

local function cor(a, r, g, b)
    if a < 0 then a = 0 elseif a > 255 then a = 255 end
    return (math.floor(a) << 24) | (b << 16) | (g << 8) | r
end

-- faixa horizontal que fica cheia no meio e some nas duas pontas
local function faixa(x, y, w, h, r, g, b, a_max, passos, cheio)
    cheio = cheio or 1.8
    for i = 0, passos - 1 do
        local x0 = math.floor(x + w * i / passos)
        local x1 = math.floor(x + w * (i + 1) / passos)
        local c = (i + 0.5) / passos
        local k = math.min(1, (1 - math.abs(c * 2 - 1)) * cheio)
        local a = a_max * k * k * (3 - 2 * k) -- curva suave
        if a >= 1 and x1 > x0 then draw.filled_rect(x0, y, x1 - x0, h, cor(a, r, g, b)) end
    end
end

local function medir(fonte, txt)
    -- correcao auditoria: fonte que nao carregou fica nil; nao entra no imgui
    local tem = fonte ~= nil
    if tem then imgui.push_font(fonte) end
    local ok, t = pcall(imgui.calc_text_size, txt)
    if tem then imgui.pop_font() end
    if ok and t then return t.x, t.y end
    return #txt * 9, 18
end

local function escrever(fonte, txt, x, y, a, r, g, b)
    local tem = fonte ~= nil
    if tem then imgui.push_font(fonte) end
    pcall(function()
        draw.text(txt, x + 1, y + 2, cor(a * 0.55, 0, 0, 0)) -- sombra macia
        draw.text(txt, x + 1, y + 1, cor(a * 0.8, 0, 0, 0))  -- sombra
        draw.text(txt, x, y, cor(a, r, g, b))
    end)
    if tem then imgui.pop_font() end
end

function coop_desenhar_placa(cx, cy, dist)
    local nome = coop_nome_dele
    if not nome or nome == "" then nome = coop_remoto and type(coop_remoto.nm) == "string" and coop_remoto.nm or "" end
    if nome == "" then nome = "Player 2" end
    nome = nome:sub(1, 16)
    local pers = coop_placa_personagem or ""

    -- some aos poucos de longe (mas nunca fica invisivel antes dos 60 m)
    local alfa = 255
    if dist and dist > 15 then alfa = 255 * math.max(0.35, 1 - (dist - 15) / 45 * 0.65) end

    local w1, h1 = medir(fonte_nome, nome)
    local w2, h2 = 0, 0
    if pers ~= "" then w2, h2 = medir(fonte_pers, pers) end
    local gap = pers ~= "" and 16 or 0
    local W = w1 + gap + w2

    local x = math.floor(cx - W / 2)
    local y = math.floor(cy - h1 - 8)
    local ly = math.floor(cy - 3) -- linha embaixo dos nomes

    -- faixa escura atras (bem leve)
    faixa(x - 26, y - 2, W + 52, ly - y + 6, 8, 6, 14, alfa * 0.42, 30, 2.2)

    -- textos
    escrever(fonte_nome, nome, x, y, alfa, 255, 255, 255)
    if pers ~= "" then
        -- pontinho entre os dois nomes
        local px = math.floor(x + w1 + gap / 2 - 1.5)
        local py = math.floor(y + h1 / 2)
        draw.filled_rect(px, py, 3, 3, cor(alfa * 0.9, 185, 150, 255))
        escrever(fonte_pers, pers, x + w1 + gap, y + (h1 - h2) - 1, alfa, 196, 168, 255)
    end

    -- linha fina lilas que some nas pontas, com um brilho fraco embaixo
    faixa(x - 18, ly, W + 36, 2, 160, 118, 255, alfa, 36, 2.0)
    faixa(x - 6, ly, W + 12, 1, 232, 218, 255, alfa * 0.75, 24, 1.6)
    faixa(x - 12, ly + 2, W + 24, 2, 150, 105, 255, alfa * 0.28, 24, 1.6)
end

-- correcao auditoria: as fontes nao carregaram (arquivos faltando no reframework\fonts):
-- sem placa, e o posicao.lua volta para o nome simples do parceiro
if not fonte_nome or not fonte_pers then coop_desenhar_placa = nil end
