-- v68: modo voo para sair do limbo (caiu fora do mapa). So funciona em quem esta HOSPEDANDO.
-- F3 liga/desliga. W A S D anda para onde a camera olha, Espaco sobe, Ctrl desce, Shift mais rapido.
-- Com o voo ligado o Leon fica parado no ar; desca perto do chao e aperte F3 para soltar.
local TECLA = 0x72 -- F3
local voo = { on = false, x = 0, y = 0, z = 0, t = os.clock() }
local antes, modo, lido_em = false, nil, -10
local aviso, aviso_ate = nil, 0

local function TR(pt, en) if coop_idioma == "en" then return en end return pt end local function k(v) return reframework:is_key_down(v) end
local function ctx()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    return cm and cm:call("getPlayerContextRef")
end
local function sou_host()
    if os.clock() - lido_em > 1 then
        lido_em = os.clock()
        local ok, st = pcall(json.load_file, "coop/status.json")
        if ok and type(st) == "table" then modo = st.modo end
    end
    return modo == "hospedar"
end

local function passo()
    local agora = k(TECLA)
    if agora and not antes then
        if voo.on then
            voo.on = false
        elseif not sou_host() then
            aviso, aviso_ate = TR("Voo (F3) so funciona em quem esta hospedando", "Fly mode (F3) only works for the host"), os.clock() + 3
        else
            local c = ctx()
            local p = c and c:call("get_Position")
            if p then
                voo.x, voo.y, voo.z, voo.on = p.x, p.y, p.z, true
                -- caindo: comeca do ultimo ponto valido que o jogo guardou, um pouco acima
                if not c:call("get_IsGround") then
                    local ok, v = pcall(function() return c:get_field("<LastValidPosition>k__BackingField") end)
                    if ok and v and p.y < v.y - 3 then voo.x, voo.y, voo.z = v.x, v.y + 2, v.z end
                end
            end
        end
    end
    antes = agora
    local dt = math.min(os.clock() - voo.t, 0.1); voo.t = os.clock()
    if not voo.on then return end
    local fx, fz = 0, 1
    pcall(function()
        local m = sdk.get_primary_camera():call("get_GameObject"):call("get_Transform"):call("get_WorldMatrix")
        fx, fz = -m[2].x, -m[2].z
        local n = math.sqrt(fx * fx + fz * fz); if n > 0.001 then fx, fz = fx / n, fz / n end
    end)
    local rx, rz = -fz, fx
    local v = (k(0x10) and 20 or 7) * dt
    if k(0x57) then voo.x, voo.z = voo.x + fx * v, voo.z + fz * v end
    if k(0x53) then voo.x, voo.z = voo.x - fx * v, voo.z - fz * v end
    if k(0x44) then voo.x, voo.z = voo.x - rx * v, voo.z - rz * v end
    if k(0x41) then voo.x, voo.z = voo.x + rx * v, voo.z + rz * v end
    if k(0x20) then voo.y = voo.y + v end
    if k(0x11) then voo.y = voo.y - v end
end

local function segurar()
    if not voo.on then return end
    local c = ctx()
    local corpo = c and c:call("get_BodyGameObject")
    if not corpo then return end
    corpo:call("get_Transform"):call("set_Position", Vector3f.new(voo.x, voo.y, voo.z))
    pcall(function()
        local cc = corpo:call("getComponent(System.Type)", sdk.typeof("via.physics.CharacterController"))
        if cc then cc:call("warp") end
    end)
end

re.on_frame(function()
    pcall(passo)
    pcall(segurar)
    if voo.on then
        draw.text(TR("VOO LIGADO (F3 solta)   W A S D anda, Espaco sobe, Ctrl desce, Shift rapido", "FLY MODE ON (F3 to drop)   W A S D move, Space up, Ctrl down, Shift faster"), 20, 400, 0xFF00FFFF)
    elseif aviso and os.clock() < aviso_ate then
        draw.text(aviso, 20, 400, 0xFF66CCEE)
    end
end)
re.on_pre_application_entry("LateUpdateBehavior", function() pcall(segurar) end)

-- v80: save carregado (o posicao.lua chama uns 2 s depois): esquece o que era da partida anterior,
-- como o Reset scripts fazia. Opcoes e escolhas do menu ficam.
coop_ao_carregar = coop_ao_carregar or {}
coop_ao_carregar[#coop_ao_carregar + 1] = function()
    voo.on = false -- com o voo ligado, o Leon ficava preso no ar do save antigo
    aviso, aviso_ate = nil, 0
end
