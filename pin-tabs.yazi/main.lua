--- @since 26.5.6
--- Plugin pin-tabs.yazi: Pestanas fijadas estilo FreeCommander (t p / t r / Ctrl+Space / t t).
--- - Fija una carpeta raiz inmutable por pestana (no se sobrescribe al navegar).
--- - Permite renombrar cualquier pestana con t r; en pestanas fijadas el nombre persiste en pestanas-fijas.toml.
--- - Navegacion libre por defecto (sin tope superior en <- / h); opcionalmente bloqueable.
--- - Al volver a una pestana fijada: mantiene subcarpetas internas, pero si saliste fuera
---   de su raiz retorna automaticamente a la carpeta fijada (como Ctrl+Space).
--- - Ctrl+Space retorna al instante a la carpeta raiz fijada de la pestana activa.
--- - Bloqueo atomico contra cierre accidental (Ctrl+c / Ctrl+w) dirigido por indice + dedup de pulsaciones rapidas.
--- - Restauracion determinista por ID de pestana (sin depender de cx.active) preservando orden de pestanas-fijas.toml.
--- - Persistencia por delta (merge sobre disco) solo ante mutaciones explicitas; nunca borra pines por cierres externos.
--- - Apila las pestanas fijadas a la izquierda (1..N) y abre nuevas pestanas al final.

local M = {}

-- ==============================================================================
-- PANEL DE CONFIGURACION RAPIDA (activar = true | desactivar = false)
-- ==============================================================================
local APILAR_FIJADAS_IZQUIERDA = true   -- Mantiene pestanas fijadas a la izquierda (1..N)
local BLOQUEAR_TOPE_SUPERIOR   = false  -- Si es true, <- / h no deja subir mas alla de la raiz fijada
local VOLVER_A_RAIZ_SI_SALIO   = true   -- Al volver a la pestana: si saliste de su arbol, vuelve a la raiz; si estas dentro, te mantiene ahi
-- ==============================================================================

local IS_WINDOWS = ya.target_family() == "windows"
local SEP = IS_WINDOWS and "\\" or "/"

local function resolve_config_dir()
	local env_dir = os.getenv("YAZI_CONFIG_HOME")
	if env_dir and env_dir ~= "" then
		return env_dir:gsub("[/\\]+$", "")
	end
	if IS_WINDOWS then
		return (os.getenv("APPDATA") or "") .. "\\yazi\\config"
	end
	local xdg = os.getenv("XDG_CONFIG_HOME")
	if xdg and xdg ~= "" then
		return xdg:gsub("/+$", "") .. "/yazi"
	end
	return (os.getenv("HOME") or "") .. "/.config/yazi"
end

local CONFIG_DIR = resolve_config_dir()

local function resolve_default_store_path(cfg_dir)
	local en_path = cfg_dir .. SEP .. "pinned-tabs.toml"
	local f_en = io.open(en_path, "r")
	if f_en then
		f_en:close()
		return en_path
	end
	local es_path = cfg_dir .. SEP .. "pestanas-fijas.toml"
	local f_es = io.open(es_path, "r")
	if f_es then
		f_es:close()
		return es_path
	end
	return en_path
end

local STORE_PATH = resolve_default_store_path(CONFIG_DIR)

local function to_clean_url_path(p)
	if not p or p == "" then return "" end
	local s = tostring(p):gsub("\\", "/")
	if s:match("^[A-Za-z]:/?$") then
		return s:sub(1, 2):upper() .. "/"
	end
	return s:gsub("/+$", "")
end

local function normalize_path(p)
	local clean = to_clean_url_path(p)
	if clean == "" then return "" end
	return clean:lower()
end

-- Retorna true si `cwd` es igual a `root` o esta dentro de alguna subcarpeta de `root`.
local function is_within_root(cwd, root)
	local n_cwd = normalize_path(cwd)
	local n_root = normalize_path(root)
	if n_cwd == "" or n_root == "" then return true end
	if n_cwd == n_root then return true end
	if n_root:sub(-1) == "/" then
		return n_cwd:sub(1, #n_root) == n_root
	end
	return n_cwd:sub(1, #n_root + 1) == (n_root .. "/")
end

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function escape_toml_str(s)
	return tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"')
end

local function parse_toml_string(val)
	if not val then return nil end
	val = trim(val)
	local first = val:sub(1, 1)
	if first == '"' then
		local buf = {}
		local i = 2
		local len = #val
		while i <= len do
			local c = val:sub(i, i)
			if c == "\\" and i < len then
				local nxt = val:sub(i + 1, i + 1)
				if nxt == '"' or nxt == "\\" then
					buf[#buf + 1] = nxt
				else
					buf[#buf + 1] = "\\" .. nxt
				end
				i = i + 2
			elseif c == '"' then
				return table.concat(buf)
			else
				buf[#buf + 1] = c
				i = i + 1
			end
		end
		return nil
	elseif first == "'" then
		return val:match("^'([^']*)'")
	end
	return nil
end

local function to_toml_path(p)
	local clean = to_clean_url_path(p)
	if clean == "" then return "" end
	return escape_toml_str(clean)
end

local function basename_of(p)
	local clean = to_clean_url_path(p)
	if clean == "" then return "pestaña" end
	if clean:match("^[A-Za-z]:/$") then
		return clean
	end
	return clean:match("([^/]+)$") or clean
end

local function display_name_of(entry)
	if not entry then return "pestaña" end
	if entry.name and entry.name ~= "" then
		return entry.name
	end
	return basename_of(entry.root)
end

local function clean_custom_name(root_path, raw_name)
	local clean = raw_name and trim(raw_name) or nil
	if not clean or clean == "" or clean == basename_of(root_path) then
		return nil
	end
	return clean
end

local function detect_custom_tab_name(tab, clean_cwd)
	local raw = tab and tab.name and trim(tab.name) or ""
	if raw == "" then return nil end
	local base = basename_of(clean_cwd)
	if raw == base then return nil end
	if clean_cwd:match("^[A-Za-z]:/$") then
		local norm_raw = raw:gsub("\\", "/"):lower()
		if norm_raw == clean_cwd:lower() or norm_raw == "/" then
			return nil
		end
	end
	return raw
end

-- Extrae un identificador estable para la pestana (nunca usa direcciones de memoria "0x...").
-- Prioriza tab.id.value / tonumber(tab.id); si es userdata puro, conserva el userdata
-- para compararlo mediante el operador `==` nativo de mlua (MetaMethod::Eq).
local function get_tab_key(tab)
	if not tab then return nil end
	local ok_raw, raw_id = pcall(function() return tab.id end)
	if not ok_raw or raw_id == nil then
		return nil
	end
	if type(raw_id) == "number" or type(raw_id) == "string" then
		return tostring(raw_id)
	end
	local ok_val, val = pcall(function() return raw_id.value end)
	if ok_val and (type(val) == "number" or type(val) == "string") then
		return tostring(val)
	end
	local ok_num, num = pcall(tonumber, raw_id)
	if ok_num and num then
		return tostring(num)
	end
	local s = tostring(raw_id)
	if s and not s:find("0x", 1, true) then
		return s
	end
	return raw_id
end

local function keys_equal(a, b)
	if a == nil or b == nil then return false end
	local ok, eq = pcall(function() return a == b end)
	return ok and eq == true
end

local function is_reordering_active()
	return (_G.YAZI_PIN_REORDER_DEPTH or 0) > 0 or _G.YAZI_PIN_REORDERING == true
end

local function push_reordering()
	_G.YAZI_PIN_REORDER_DEPTH = (_G.YAZI_PIN_REORDER_DEPTH or 0) + 1
	_G.YAZI_PIN_REORDERING = true
end

local function pop_reordering()
	local d = (_G.YAZI_PIN_REORDER_DEPTH or 0) - 1
	if d <= 0 then
		_G.YAZI_PIN_REORDER_DEPTH = 0
		_G.YAZI_PIN_REORDERING = false
	else
		_G.YAZI_PIN_REORDER_DEPTH = d
		_G.YAZI_PIN_REORDERING = true
	end
end

local function find_pinned_entry(key)
	if key == nil then return nil, nil end
	local list = _G.YAZI_PINNED_TABS
	if not list then return nil, nil end
	for i = 1, #list do
		local entry = list[i]
		if entry and keys_equal(entry.key, key) then
			return i, entry
		end
	end
	return nil, nil
end

local function find_tab_index_by_key(key)
	if key == nil or not cx or not cx.tabs then return nil end
	for i = 1, #cx.tabs do
		if keys_equal(get_tab_key(cx.tabs[i]), key) then
			return i
		end
	end
	return nil
end

local function is_tab_pinned_raw(tab)
	local key = get_tab_key(tab)
	local idx = find_pinned_entry(key)
	return idx ~= nil
end

local function set_pinned_entry(key, root_path, custom_name)
	if key == nil then return end
	local clean_root = to_clean_url_path(root_path)
	if clean_root == "" then return end
	local clean_name = clean_custom_name(clean_root, custom_name)
	_G.YAZI_PINNED_TABS = _G.YAZI_PINNED_TABS or {}
	local idx, entry = find_pinned_entry(key)
	if idx and entry then
		entry.root = clean_root
		if custom_name ~= nil then
			entry.name = clean_name
		end
	else
		_G.YAZI_PINNED_TABS[#_G.YAZI_PINNED_TABS + 1] = {
			key = key,
			root = clean_root,
			name = clean_name,
		}
	end
end

local function remove_pinned_entry(key)
	local idx = find_pinned_entry(key)
	if idx then
		table.remove(_G.YAZI_PINNED_TABS, idx)
	end
end

local function add_offline_entry(root_path, custom_name)
	_G.YAZI_PINNED_OFFLINE = _G.YAZI_PINNED_OFFLINE or {}
	local clean = to_clean_url_path(root_path)
	if clean == "" then return end
	local norm = normalize_path(clean)
	local clean_name = clean_custom_name(clean, custom_name)
	for _, off in ipairs(_G.YAZI_PINNED_OFFLINE) do
		local off_root = type(off) == "table" and off.root or off
		if normalize_path(off_root) == norm then
			if type(off) == "table" and clean_name ~= nil then
				off.name = clean_name
			end
			return
		end
	end
	_G.YAZI_PINNED_OFFLINE[#_G.YAZI_PINNED_OFFLINE + 1] = {
		root = clean,
		name = clean_name,
	}
end

local function remove_offline_entry_by_root(root_path)
	if not _G.YAZI_PINNED_OFFLINE then return end
	local norm = normalize_path(root_path)
	if norm == "" then return end
	for i = #_G.YAZI_PINNED_OFFLINE, 1, -1 do
		local off = _G.YAZI_PINNED_OFFLINE[i]
		local off_root = type(off) == "table" and off.root or off
		if normalize_path(off_root) == norm then
			table.remove(_G.YAZI_PINNED_OFFLINE, i)
		end
	end
end

-- Calcula cuantos pasos adyacentes (-1 izquierda / +1 derecha) debe moverse la pestana
-- activa para mantener TODAS las fijadas apiladas a la izquierda (1..N) sin alterar su orden.
local function compute_active_move_delta()
	if not APILAR_FIJADAS_IZQUIERDA then
		return 0
	end
	if not cx or not cx.tabs or #cx.tabs < 2 then
		return 0
	end
	local total = #cx.tabs
	local active_idx = cx.tabs.idx
	if not active_idx or active_idx < 1 or active_idx > total then
		return 0
	end

	local active_pinned = is_tab_pinned_raw(cx.tabs[active_idx])
	if active_pinned then
		local first_unpin = nil
		for i = 1, total do
			if not is_tab_pinned_raw(cx.tabs[i]) then
				first_unpin = i
				break
			end
		end
		if first_unpin and active_idx > first_unpin then
			return -(active_idx - first_unpin)
		end
	else
		local last_pin = nil
		for i = total, 1, -1 do
			if is_tab_pinned_raw(cx.tabs[i]) then
				last_pin = i
				break
			end
		end
		if last_pin and active_idx < last_pin then
			return last_pin - active_idx
		end
	end
	return 0
end

local function load_saved_entries()
	local entries = {}
	local f = io.open(STORE_PATH, "r")
	if not f then
		return entries
	end
	local raw = f:read("*a") or ""
	f:close()

	-- Retirar posible UTF-8 BOM inicial para tolerar ediciones externas en Windows
	raw = raw:gsub("^\239\187\191", "")

	local cur = nil
	local function flush()
		if cur and cur.root and cur.root ~= "" then
			entries[#entries + 1] = {
				root = cur.root,
				name = clean_custom_name(cur.root, cur.name),
			}
		end
		cur = nil
	end

	for line in raw:gmatch("[^\r\n]+") do
		local t = trim(line)
		if t ~= "" and t:sub(1, 1) ~= "#" then
			if t:match("^%[%[fijada%]%]") then
				flush()
				cur = {}
			elseif t:match("^%[") then
				flush()
			else
				local r_raw = t:match("^ruta%s*=%s*(.+)$")
				if r_raw then
					local r = parse_toml_string(r_raw)
					if r and r ~= "" then
						local clean = to_clean_url_path(r)
						if clean ~= "" then
							if not cur then
								cur = {}
							elseif cur.root then
								flush()
								cur = {}
							end
							cur.root = clean
						end
					end
				else
					local n_raw = t:match("^nombre%s*=%s*(.+)$")
					if n_raw and cur then
						local n = parse_toml_string(n_raw)
						if n and trim(n) ~= "" then
							cur.name = trim(n)
						end
					end
				end
			end
		end
	end
	flush()
	return entries
end

local function write_saved_entries(entries)
	local out = {
		"# ==============================================================================",
		"# PESTANAS FIJADAS (pin-tabs.yazi - atajos: t p fijar | t r renombrar | Ctrl+Space raiz)",
		"# ==============================================================================",
		"# Administrado automaticamente por pin-tabs.yazi (estilo FreeCommander).",
		"# Cada pestana fijada conserva su carpeta raiz original (no se sobrescribe al navegar),",
		"# admite un alias persistente opcional (nombre = \"...\") y se restaura aqui al abrir.",
		"# ==============================================================================",
		"",
	}
	for _, e in ipairs(entries) do
		out[#out + 1] = "[[fijada]]"
		out[#out + 1] = string.format('ruta = "%s"', to_toml_path(e.root))
		if e.name and e.name ~= "" then
			out[#out + 1] = string.format('nombre = "%s"', escape_toml_str(e.name))
		end
		out[#out + 1] = ""
	end
	local f = io.open(STORE_PATH, "wb")
	if f then
		f:write(table.concat(out, "\n"))
		f:close()
	end
end

local function entries_signature(entries)
	local parts = {}
	for i = 1, #entries do
		local e = entries[i]
		parts[i] = normalize_path(e.root or "") .. "\t" .. (e.name or "")
	end
	return table.concat(parts, "\n")
end

local function get_alive_pinned_in_visual_order()
	if not cx or not cx.tabs then
		return nil, 0
	end
	local alive = {}
	local alive_keys = {}
	for i = 1, #cx.tabs do
		local key = get_tab_key(cx.tabs[i])
		local _, entry = find_pinned_entry(key)
		if entry and entry.root and entry.root ~= "" then
			alive[#alive + 1] = entry
			alive_keys[entry] = true
		end
	end
	local missing_count = 0
	if _G.YAZI_PINNED_TABS then
		for _, entry in ipairs(_G.YAZI_PINNED_TABS) do
			if not alive_keys[entry] then
				missing_count = missing_count + 1
			end
		end
	end
	return alive, missing_count
end

-- Persistencia por delta sobre disco (read-merge-write):
-- evita que una instancia abierta pise cambios realizados en otra ventana de Yazi
-- y preserva intactas las rutas offline o agregadas externamente.
local function persist_mutation(op, payload)
	if _G.YAZI_PIN_RESTORING then
		return
	end
	local disk = load_saved_entries()
	local result = {}
	local seen = {}

	local function push_unique(root, name)
		local clean = to_clean_url_path(root)
		local n = normalize_path(clean)
		if n == "" or seen[n] then return end
		seen[n] = true
		result[#result + 1] = {
			root = clean,
			name = clean_custom_name(clean, name),
		}
	end

	if op == "add" then
		local target_root = to_clean_url_path(payload and payload.root or "")
		local target_norm = normalize_path(target_root)
		local target_name = clean_custom_name(target_root, payload and payload.name or nil)
		local updated = false
		for _, d in ipairs(disk) do
			if normalize_path(d.root) == target_norm then
				push_unique(target_root, target_name ~= nil and target_name or d.name)
				updated = true
			else
				push_unique(d.root, d.name)
			end
		end
		if not updated and target_norm ~= "" then
			push_unique(target_root, target_name)
		end
	elseif op == "remove" then
		local target_norm = normalize_path(payload and payload.root or "")
		for _, d in ipairs(disk) do
			if normalize_path(d.root) ~= target_norm then
				push_unique(d.root, d.name)
			end
		end
	elseif op == "rename" then
		local target_root = to_clean_url_path(payload and payload.root or "")
		local target_norm = normalize_path(target_root)
		local target_name = clean_custom_name(target_root, payload and payload.name or nil)
		local updated = false
		for _, d in ipairs(disk) do
			if normalize_path(d.root) == target_norm then
				push_unique(d.root, target_name)
				updated = true
			else
				push_unique(d.root, d.name)
			end
		end
		if not updated and target_norm ~= "" then
			push_unique(target_root, target_name)
		end
	elseif op == "reorder" then
		local ordered = payload or {}
		local disk_by_norm = {}
		for _, d in ipairs(disk) do
			local n = normalize_path(d.root)
			if n ~= "" and not disk_by_norm[n] then
				disk_by_norm[n] = d
			end
		end
		local ordered_norms = {}
		local ordered_list = {}
		for _, e in ipairs(ordered) do
			local n = normalize_path(e.root)
			if n ~= "" and not ordered_norms[n] then
				ordered_norms[n] = true
				local d = disk_by_norm[n]
				ordered_list[#ordered_list + 1] = {
					root = e.root,
					name = e.name ~= nil and e.name or (d and d.name or nil),
				}
			end
		end
		-- Reemplaza en sus slots relativos las entradas locales manteniendo intactas las demas
		local oi = 1
		for _, d in ipairs(disk) do
			local n = normalize_path(d.root)
			if ordered_norms[n] then
				if ordered_list[oi] then
					push_unique(ordered_list[oi].root, ordered_list[oi].name)
					oi = oi + 1
				end
			else
				push_unique(d.root, d.name)
			end
		end
		while oi <= #ordered_list do
			push_unique(ordered_list[oi].root, ordered_list[oi].name)
			oi = oi + 1
		end
	else
		return
	end

	local prev_sig = entries_signature(disk)
	local next_sig = entries_signature(result)
	if next_sig ~= prev_sig then
		write_saved_entries(result)
	end
	_G.YAZI_PIN_LAST_SAVED_SIG = next_sig
end

-- Sincroniza el orden visual cuando el usuario intercambia pestanas fijadas (p. ej. { / }).
-- NUNCA elimina entradas de pestanas-fijas.toml si una pestana fijada desaparece por cierre externo.
local function sync_pinned_state_on_tab_event()
	if _G.YAZI_PIN_RESTORING or is_reordering_active() then
		return
	end
	local alive, missing_count = get_alive_pinned_in_visual_order()
	if not alive then
		return
	end
	if missing_count > 0 then
		-- Una pestana fijada fue cerrada externamente (p. ej. projects.yazi o tab_close):
		-- preservar su definicion en memoria offline y NO borrarla de pestanas-fijas.toml.
		local alive_set = {}
		for _, e in ipairs(alive) do
			alive_set[e] = true
		end
		if _G.YAZI_PINNED_TABS then
			for _, e in ipairs(_G.YAZI_PINNED_TABS) do
				if not alive_set[e] and e.root and e.root ~= "" then
					add_offline_entry(e.root, e.name)
				end
			end
		end
		_G.YAZI_PINNED_TABS = alive
		_G.YAZI_PIN_LAST_ORDER_SIG = entries_signature(alive)
		return
	end

	_G.YAZI_PINNED_TABS = alive
	local order_sig = entries_signature(alive)
	if _G.YAZI_PIN_LAST_ORDER_SIG and order_sig ~= _G.YAZI_PIN_LAST_ORDER_SIG and #alive > 1 then
		_G.YAZI_PIN_LAST_ORDER_SIG = order_sig
		persist_mutation("reorder", alive)
	else
		_G.YAZI_PIN_LAST_ORDER_SIG = order_sig
	end
end

local function render_now()
	if ui and ui.render then
		ui.render()
	elseif ya and ya.render then
		ya.render()
	end
end

local get_active_key_and_idx_sync = ya.sync(function()
	local tab = cx and cx.active
	local idx = cx and cx.tabs and cx.tabs.idx or 0
	return get_tab_key(tab), idx, (cx and cx.tabs) and #cx.tabs or 0
end)

local get_tab_index_by_key_sync = ya.sync(function(_, key)
	return find_tab_index_by_key(key)
end)

local function wait_for_active_key(target_key, max_iters)
	for _ = 1, (max_iters or 12) do
		local cur_key = get_active_key_and_idx_sync()
		if keys_equal(cur_key, target_key) then
			return true
		end
		ya.sleep(0.02)
	end
	return false
end

-- Mueve una pestana concreta (identificada por su key) hasta target_pos verificando en cada paso
-- que sigue activa para no desplazar accidentalmente otra pestana.
local function move_tab_key_to_position(target_key, target_pos)
	local max_steps = 16
	for _ = 1, max_steps do
		local cur_pos = get_tab_index_by_key_sync(target_key)
		if not cur_pos or cur_pos == target_pos then
			return cur_pos == target_pos
		end
		local active_key = get_active_key_and_idx_sync()
		if not keys_equal(active_key, target_key) then
			ya.emit("tab_switch", { cur_pos - 1 })
			if not wait_for_active_key(target_key, 10) then
				return false
			end
		end
		local dir = (target_pos < cur_pos) and -1 or 1
		ya.emit("tab_swap", { dir })
		for _ = 1, 10 do
			ya.sleep(0.02)
			local new_pos = get_tab_index_by_key_sync(target_key)
			if new_pos and new_pos ~= cur_pos then
				break
			end
		end
	end
	return get_tab_index_by_key_sync(target_key) == target_pos
end

local step_rebalance_sync = ya.sync(function()
	local delta = compute_active_move_delta()
	if delta == 0 then
		return 0, nil, 0
	end
	local tab = cx and cx.active
	local key = get_tab_key(tab)
	local idx = cx and cx.tabs and cx.tabs.idx or 0
	return delta, key, idx
end)

-- Rebalancea la pestana activa usando el delta real calculado en vivo en cada paso.
local function run_live_rebalance()
	if not APILAR_FIJADAS_IZQUIERDA then
		return
	end
	for _ = 1, 16 do
		local delta, key, old_idx = step_rebalance_sync()
		if not delta or delta == 0 or key == nil then
			break
		end
		local dir = (delta < 0) and -1 or 1
		ya.emit("tab_swap", { dir })
		local moved = false
		for _ = 1, 10 do
			ya.sleep(0.02)
			local cur_pos = get_tab_index_by_key_sync(key)
			if cur_pos and cur_pos ~= old_idx then
				moved = true
				break
			end
		end
		if not moved then
			break
		end
	end
end

local toggle_active_sync = ya.sync(function()
	_G.YAZI_PINNED_TABS = _G.YAZI_PINNED_TABS or {}
	local tab = cx and cx.active
	local key = get_tab_key(tab)
	if key == nil then
		return nil, "", 0, false, nil
	end
	local cwd = tab and tab.current and tab.current.cwd and tostring(tab.current.cwd) or ""
	local clean_cwd = to_clean_url_path(cwd)
	local idx, entry = find_pinned_entry(key)
	local now_pinned
	local label_name
	local had_custom_name = false

	if idx and entry then
		label_name = display_name_of(entry)
		had_custom_name = (entry.name ~= nil and entry.name ~= "")
		local old_root = entry.root
		remove_pinned_entry(key)
		remove_offline_entry_by_root(old_root)
		persist_mutation("remove", { root = old_root })
		now_pinned = false
	else
		if clean_cwd == "" then
			return nil, "", 0, false, nil
		end
		local custom = detect_custom_tab_name(tab, clean_cwd)
		set_pinned_entry(key, clean_cwd, custom)
		remove_offline_entry_by_root(clean_cwd)
		persist_mutation("add", { root = clean_cwd, name = custom })
		label_name = custom or basename_of(clean_cwd)
		now_pinned = true
	end

	local alive = get_alive_pinned_in_visual_order()
	if alive then
		_G.YAZI_PINNED_TABS = alive
		_G.YAZI_PIN_LAST_ORDER_SIG = entries_signature(alive)
	end

	local delta = compute_active_move_delta()
	if delta ~= 0 then
		push_reordering()
	end
	_G.YAZI_PIN_LAST_ACTIVE_KEY = key
	render_now()
	return now_pinned, label_name, delta, had_custom_name, key
end)

local begin_create_sync = ya.sync(function()
	local tab = cx and cx.active
	local cwd = tab and tab.current and tab.current.cwd and tostring(tab.current.cwd) or ""
	local total = (cx and cx.tabs) and #cx.tabs or 0
	local active_idx = (cx and cx.tabs and cx.tabs.idx) or total
	if APILAR_FIJADAS_IZQUIERDA then
		push_reordering()
	end
	return to_clean_url_path(cwd), total, active_idx
end)

local finish_rebalance_sync = ya.sync(function(_, sync_order_to_disk)
	pop_reordering()
	local active_key = get_tab_key(cx and cx.active)
	if active_key ~= nil then
		_G.YAZI_PIN_LAST_ACTIVE_KEY = active_key
	end
	if not is_reordering_active() and not _G.YAZI_PIN_RESTORING then
		local alive, missing_count = get_alive_pinned_in_visual_order()
		if alive and missing_count == 0 then
			_G.YAZI_PINNED_TABS = alive
			local order_sig = entries_signature(alive)
			if sync_order_to_disk and #alive > 1 and order_sig ~= _G.YAZI_PIN_LAST_ORDER_SIG then
				persist_mutation("reorder", alive)
			end
			_G.YAZI_PIN_LAST_ORDER_SIG = order_sig
		end
	end
	render_now()
end)

-- Cierre atomico y dirigido en el hilo principal:
-- verifica si la pestana activa esta fijada, bloquea pulsaciones duplicadas sobre el mismo ID
-- mientras el cierre esta en vuelo, y emite `tab_close` al indice exacto en vez de `close` generico.
local try_close_active_sync = ya.sync(function()
	local tabs = cx and cx.tabs
	local tab = cx and cx.active
	if not tabs or not tab or #tabs == 0 then
		return "none", ""
	end
	local key = get_tab_key(tab)
	local _, entry = find_pinned_entry(key)
	if entry then
		return "pinned", display_name_of(entry)
	end

	local now = os.clock()
	_G.YAZI_PIN_CLOSING_KEYS = _G.YAZI_PIN_CLOSING_KEYS or {}
	local alive_keys = {}
	for i = 1, #tabs do
		local k = get_tab_key(tabs[i])
		if k ~= nil then
			alive_keys[tostring(k)] = true
		end
	end
	for k_str, ts in pairs(_G.YAZI_PIN_CLOSING_KEYS) do
		if (not alive_keys[k_str]) or (now - ts) > 0.5 then
			_G.YAZI_PIN_CLOSING_KEYS[k_str] = nil
		end
	end

	local key_str = key ~= nil and tostring(key) or nil
	if key_str and _G.YAZI_PIN_CLOSING_KEYS[key_str] then
		return "in_flight", ""
	end
	if key_str then
		_G.YAZI_PIN_CLOSING_KEYS[key_str] = now
	end

	local total = #tabs
	local active_idx = tabs.idx
	if total > 1 and active_idx and active_idx >= 1 and active_idx <= total then
		ya.emit("tab_close", { active_idx - 1 })
	else
		ya.emit("close", {})
	end
	return "closed", ""
end)

local get_active_pin_home_sync = ya.sync(function()
	local tab = cx and cx.active
	local key = get_tab_key(tab)
	local _, entry = find_pinned_entry(key)
	if not entry or not entry.root or entry.root == "" then
		return false, "", "", ""
	end
	local cwd = tab and tab.current and tab.current.cwd and tostring(tab.current.cwd) or ""
	return true, entry.root, to_clean_url_path(cwd), display_name_of(entry)
end)

local get_active_rename_info_sync = ya.sync(function()
	local tab = cx and cx.active
	if not tab then
		return false, "", ""
	end
	local key = get_tab_key(tab)
	local _, entry = find_pinned_entry(key)
	if entry and entry.root and entry.root ~= "" then
		return true, display_name_of(entry), basename_of(entry.root)
	end
	local cwd = tab.current and tab.current.cwd and tostring(tab.current.cwd) or ""
	local default_name = basename_of(cwd)
	local cur_name = (tab.name and trim(tab.name) ~= "") and trim(tab.name) or default_name
	return false, cur_name, default_name
end)

local set_active_pinned_name_sync = ya.sync(function(_, new_name)
	local tab = cx and cx.active
	local key = get_tab_key(tab)
	local _, entry = find_pinned_entry(key)
	if not entry then
		return false, "", false, ""
	end
	local default_name = basename_of(entry.root)
	local clean = trim(new_name or "")
	local was_reset = false
	if clean == "" or clean == default_name then
		entry.name = nil
		was_reset = true
	else
		entry.name = clean
	end
	persist_mutation("rename", { root = entry.root, name = entry.name })
	local alive = get_alive_pinned_in_visual_order()
	if alive then
		_G.YAZI_PINNED_TABS = alive
		_G.YAZI_PIN_LAST_ORDER_SIG = entries_signature(alive)
	end
	render_now()
	return true, display_name_of(entry), was_reset, default_name
end)

local reload_names_from_disk_sync = ya.sync(function()
	local saved = load_saved_entries()
	if not saved then return end
	local name_by_root = {}
	local seen_in_disk = {}
	for _, s in ipairs(saved) do
		local n = normalize_path(s.root)
		if n ~= "" then
			seen_in_disk[n] = true
			name_by_root[n] = s.name
		end
	end
	if _G.YAZI_PINNED_TABS then
		for _, entry in ipairs(_G.YAZI_PINNED_TABS) do
			local n = normalize_path(entry.root)
			if seen_in_disk[n] then
				entry.name = name_by_root[n]
			end
		end
	end
	if _G.YAZI_PINNED_OFFLINE then
		for i, off in ipairs(_G.YAZI_PINNED_OFFLINE) do
			if type(off) == "table" and off.root then
				local n = normalize_path(off.root)
				if seen_in_disk[n] then
					off.name = name_by_root[n]
				end
			elseif type(off) == "string" then
				local n = normalize_path(off)
				_G.YAZI_PINNED_OFFLINE[i] = { root = off, name = seen_in_disk[n] and name_by_root[n] or nil }
			end
		end
	end
	local alive = get_alive_pinned_in_visual_order()
	if alive then
		_G.YAZI_PINNED_TABS = alive
		_G.YAZI_PIN_LAST_ORDER_SIG = entries_signature(alive)
	end
	_G.YAZI_PIN_LAST_SAVED_SIG = entries_signature(saved)
	render_now()
end)

local get_startup_snapshot_sync = ya.sync(function()
	if not cx or not cx.tabs or #cx.tabs == 0 then
		return 0, nil, "", {}
	end
	local tabs_info = {}
	for i = 1, #cx.tabs do
		local t = cx.tabs[i]
		local cwd = t and t.current and t.current.cwd and tostring(t.current.cwd) or ""
		tabs_info[i] = {
			key = get_tab_key(t),
			cwd = to_clean_url_path(cwd),
		}
	end
	return #cx.tabs, tabs_info[1].key, tabs_info[1].cwd, tabs_info
end)

local get_tab_keys_sync = ya.sync(function()
	local keys = {}
	if cx and cx.tabs then
		for i = 1, #cx.tabs do
			local k = get_tab_key(cx.tabs[i])
			if k ~= nil then
				keys[#keys + 1] = k
			end
		end
	end
	return keys
end)

local find_new_tab_key_sync = ya.sync(function(_, known_keys)
	if not cx or not cx.tabs then
		return nil
	end
	for i = 1, #cx.tabs do
		local k = get_tab_key(cx.tabs[i])
		if k ~= nil then
			local existed = false
			for j = 1, #known_keys do
				if keys_equal(k, known_keys[j]) then
					existed = true
					break
				end
			end
			if not existed then
				return k
			end
		end
	end
	return nil
end)

local mark_tab_key_pinned_sync = ya.sync(function(_, key, root_path, custom_name)
	if key == nil or not find_tab_index_by_key(key) then
		return false
	end
	set_pinned_entry(key, root_path, custom_name)
	render_now()
	return true
end)

local close_tab_key_if_unpinned_sync = ya.sync(function(_, key)
	if key == nil then return false end
	if find_pinned_entry(key) ~= nil then return false end
	local idx = find_tab_index_by_key(key)
	if idx and cx and cx.tabs and #cx.tabs > 1 then
		ya.emit("tab_close", { idx - 1 })
		return true
	end
	return false
end)

local add_offline_pinned_sync = ya.sync(function(_, root_path, custom_name)
	add_offline_entry(root_path, custom_name)
end)

local finish_restore_sync = ya.sync(function()
	_G.YAZI_PIN_RESTORING = false
	_G.YAZI_PIN_REORDER_DEPTH = 0
	_G.YAZI_PIN_REORDERING = false
	_G.YAZI_PIN_LAST_ACTIVE_KEY = get_tab_key(cx and cx.active)
	local alive = get_alive_pinned_in_visual_order()
	if alive then
		_G.YAZI_PINNED_TABS = alive
		_G.YAZI_PIN_LAST_ORDER_SIG = entries_signature(alive)
	end
	_G.YAZI_PIN_LAST_SAVED_SIG = entries_signature(load_saved_entries())
	render_now()
end)

local function apply_tab_rename_for_key(target_key, custom_name)
	if not target_key or not custom_name or custom_name == "" then
		return
	end
	local cur_pos = get_tab_index_by_key_sync(target_key)
	if not cur_pos then return end
	local active_key = get_active_key_and_idx_sync()
	if not keys_equal(active_key, target_key) then
		ya.emit("tab_switch", { cur_pos - 1 })
		if not wait_for_active_key(target_key, 10) then
			return
		end
	end
	pcall(ya.emit, "tab_rename", { custom_name })
end

function M:setup()
	_G.YAZI_PINNED_TABS = _G.YAZI_PINNED_TABS or {}
	_G.YAZI_PINNED_OFFLINE = _G.YAZI_PINNED_OFFLINE or {}
	_G.YAZI_PIN_REORDER_DEPTH = _G.YAZI_PIN_REORDER_DEPTH or 0
	_G.YAZI_PIN_CLOSING_KEYS = _G.YAZI_PIN_CLOSING_KEYS or {}

	_G.YAZI_IS_TAB_PINNED = function(tab)
		return is_tab_pinned_raw(tab)
	end

	_G.YAZI_GET_PINNED_ROOT = function(tab)
		local key = get_tab_key(tab)
		local _, entry = find_pinned_entry(key)
		return entry and entry.root or nil
	end

	_G.YAZI_GET_PINNED_NAME = function(tab)
		local key = get_tab_key(tab)
		local _, entry = find_pinned_entry(key)
		if not entry then return nil end
		return display_name_of(entry)
	end

	-- Impide subir con ← / h mas alla de la carpeta raiz fijada solo si BLOQUEAR_TOPE_SUPERIOR esta activo
	_G.YAZI_CAN_LEAVE_ACTIVE_TAB = function()
		if not BLOQUEAR_TOPE_SUPERIOR then
			return true, nil
		end
		local tab = cx and cx.active
		local key = get_tab_key(tab)
		local _, entry = find_pinned_entry(key)
		if not entry or not entry.root then
			return true, nil
		end
		local cwd = tab and tab.current and tab.current.cwd and tostring(tab.current.cwd) or ""
		if normalize_path(cwd) == normalize_path(entry.root) then
			return false, entry.root
		end
		return true, nil
	end

	-- Mantiene fijadas apiladas a la izquierda, sincroniza reordenamiento voluntario de fijadas
	-- y retorna a la raiz fijada si se vuelve a una pestana que salio fuera de su arbol
	ps.sub("tab", function()
		if _G.YAZI_PIN_RESTORING or is_reordering_active() then return end
		local active_tab = cx and cx.active
		local active_key = get_tab_key(active_tab)
		local tab_changed = active_key ~= nil and not keys_equal(active_key, _G.YAZI_PIN_LAST_ACTIVE_KEY)
		if active_key ~= nil then
			_G.YAZI_PIN_LAST_ACTIVE_KEY = active_key
		end

		if _G.YAZI_PINNED_TABS and #_G.YAZI_PINNED_TABS > 0 then
			local delta = compute_active_move_delta()
			if delta ~= 0 then
				push_reordering()
				-- En Yazi 26.5.6 ya.emit("plugin", { nombre, args_str }) solo acepta 2 posicionales:
				-- pasar un unico string de argumentos ("rebalance <delta>") y recalcular en vivo.
				ya.emit("plugin", { "pin-tabs", "rebalance " .. tostring(delta) })
				return
			end
			sync_pinned_state_on_tab_event()

			if tab_changed and VOLVER_A_RAIZ_SI_SALIO then
				local _, entry = find_pinned_entry(active_key)
				if entry and entry.root and entry.root ~= "" then
					local cwd = active_tab and active_tab.current and active_tab.current.cwd and tostring(active_tab.current.cwd) or ""
					if cwd ~= "" and not is_within_root(cwd, entry.root) then
						ya.emit("plugin", { "pin-tabs", "auto_home" })
					end
				end
			end
		end
	end)

	local saved = load_saved_entries()
	if #saved > 0 and not _G.YAZI_PIN_RESTORE_DISPATCHED then
		_G.YAZI_PIN_RESTORE_DISPATCHED = true
		_G.YAZI_PIN_RESTORING = true
		ya.emit("plugin", { "pin-tabs", "restore" })
	end
end

function M:entry(job)
	local action = (job and job.args and job.args[1]) or "toggle"

	if action == "toggle" then
		local now_pinned, name, delta, had_custom_name = toggle_active_sync()
		if now_pinned == false and had_custom_name then
			pcall(ya.emit, "tab_rename", { "" })
		end
		if delta and delta ~= 0 then
			run_live_rebalance()
			finish_rebalance_sync(true)
		end
		if now_pinned == true then
			local hint = BLOQUEAR_TOPE_SUPERIOR
				and "←/h respeta este tope"
				or (VOLVER_A_RAIZ_SI_SALIO and "libre; si sales, al volver regresa aquí" or "navegación libre")
			ya.notify({
				title = "Pestaña fijada",
				content = string.format("Raíz fijada en '%s' (%s) · t r renombra · Ctrl+Space vuelve aquí · t p desfija.", name, hint),
				timeout = 3.0,
				level = "info",
			})
		elseif now_pinned == false then
			ya.notify({
				title = "Pestaña desfijada",
				content = string.format("'%s' liberada (navegación y cierre sin bloqueo)", name),
				timeout = 2.2,
				level = "info",
			})
		else
			ya.notify({
				title = "Pestañas fijadas",
				content = "No se pudo identificar la pestaña activa",
				timeout = 3,
				level = "error",
			})
		end
		return
	end

	if action == "rename" then
		local is_pinned, current_name, default_name = get_active_rename_info_sync()
		local title = is_pinned
			and "Renombrar pestaña fijada (vacío = original):"
			or "Renombrar pestaña (vacío = carpeta actual):"
		local value, event = ya.input({
			title = title,
			value = current_name,
			pos = { "center", w = 56 },
		})
		if event ~= 1 or value == nil then
			return
		end
		local new_name = trim(value)
		if is_pinned then
			local ok, applied_name, was_reset = set_active_pinned_name_sync(new_name)
			if not ok then
				return
			end
			if was_reset then
				pcall(ya.emit, "tab_rename", { "" })
				ya.notify({
					title = "Pestaña fijada",
					content = string.format("Nombre restaurado a '%s'", applied_name),
					timeout = 2.0,
					level = "info",
				})
			else
				pcall(ya.emit, "tab_rename", { applied_name })
				ya.notify({
					title = "Pestaña fijada",
					content = string.format("Renombrada a '%s' (guardado en pestanas-fijas.toml)", applied_name),
					timeout = 2.2,
					level = "info",
				})
			end
		else
			if new_name == "" or new_name == default_name then
				pcall(ya.emit, "tab_rename", { "" })
				ya.notify({
					title = "Pestaña",
					content = "Nombre restaurado a la carpeta actual",
					timeout = 1.8,
					level = "info",
				})
			else
				pcall(ya.emit, "tab_rename", { new_name })
				ya.notify({
					title = "Pestaña",
					content = string.format("Renombrada a '%s'", new_name),
					timeout = 1.8,
					level = "info",
				})
			end
		end
		return
	end

	if action == "reload-silent" then
		reload_names_from_disk_sync()
		return
	end

	if action == "create" then
		if not APILAR_FIJADAS_IZQUIERDA then
			ya.emit("tab_create", { current = true })
			return
		end
		local cwd, total, active_idx = begin_create_sync()
		if total > 0 and active_idx < total then
			ya.emit("tab_switch", { total - 1 })
			for _ = 1, 10 do
				ya.sleep(0.02)
				local _, cur_idx, cur_total = get_active_key_and_idx_sync()
				if cur_idx >= cur_total and cur_total > 0 then
					break
				end
			end
		end
		local known_keys = get_tab_keys_sync()
		if cwd ~= "" then
			ya.emit("tab_create", { Url(cwd) })
		else
			ya.emit("tab_create", { current = true })
		end
		for _ = 1, 15 do
			ya.sleep(0.025)
			if find_new_tab_key_sync(known_keys) ~= nil then
				break
			end
		end
		run_live_rebalance()
		finish_rebalance_sync(false)
		return
	end

	if action == "rebalance" then
		run_live_rebalance()
		finish_rebalance_sync(false)
		return
	end

	if action == "auto_home" then
		local pinned, root, cwd, label_name = get_active_pin_home_sync()
		if not pinned or root == "" or is_within_root(cwd, root) then
			return
		end
		local cha = fs.cha(Url(root))
		if cha and cha.is_dir then
			ya.emit("cd", { Url(root) })
			ya.notify({
				title = "Pestaña fijada",
				content = string.format("Retornando a la raíz fijada: '%s'", label_name ~= "" and label_name or basename_of(root)),
				timeout = 1.4,
				level = "info",
			})
		end
		return
	end

	if action == "home" then
		local pinned, root, cwd, label_name = get_active_pin_home_sync()
		if not pinned then
			ya.notify({
				title = "Pestaña no fijada",
				content = "Esta pestaña no está fijada (pulsa t p para fijar su carpeta raíz)",
				timeout = 2.0,
				level = "info",
			})
			return
		end

		local root_name = (label_name and label_name ~= "") and label_name or basename_of(root)
		if normalize_path(cwd) == normalize_path(root) then
			ya.notify({
				title = "Pestaña fijada",
				content = string.format("Ya estás en la raíz fijada: '%s'", root_name),
				timeout = 1.4,
				level = "info",
			})
			return
		end

		local cha = fs.cha(Url(root))
		if cha and cha.is_dir then
			ya.emit("cd", { Url(root) })
			ya.notify({
				title = "Pestaña fijada",
				content = string.format("Volviendo a la raíz fijada: '%s'", root_name),
				timeout = 1.5,
				level = "info",
			})
		else
			ya.notify({
				title = "Pestaña fijada",
				content = string.format("La carpeta fijada no está disponible: %s", root),
				timeout = 3.0,
				level = "warn",
			})
		end
		return
	end

	if action == "close" then
		local status, name = try_close_active_sync()
		if status == "pinned" then
			ya.notify({
				title = "Pestaña fijada",
				content = string.format("'%s' está fijada. Pulsa t p para desfijarla antes de cerrar.", name),
				timeout = 2.8,
				level = "warn",
			})
		end
		return
	end

	if action == "restore" then
		ya.sleep(0.08)
		local saved = load_saved_entries()
		if #saved == 0 then
			finish_restore_sync()
			return
		end

		local tab_count, init_key, init_cwd, init_tabs = get_startup_snapshot_sync()
		if tab_count == 0 then
			finish_restore_sync()
			return
		end

		local norm_init = normalize_path(init_cwd)
		local home = normalize_path(os.getenv("USERPROFILE") or os.getenv("HOME") or "")
		local init_was_pinned = false
		local created_any = false
		local claimed_init_keys = {}
		local ordered_pinned = {}

		local function find_unclaimed_init_tab(target_norm)
			for _, it in ipairs(init_tabs) do
				if it.key ~= nil and normalize_path(it.cwd) == target_norm then
					local already = false
					for _, ck in ipairs(claimed_init_keys) do
						if keys_equal(ck, it.key) then
							already = true
							break
						end
					end
					if not already then
						return it.key
					end
				end
			end
			return nil
		end

		for _, item in ipairs(saved) do
			local clean_p = to_clean_url_path(item.root)
			local custom_name = item.name
			local cha = fs.cha(Url(clean_p))
			if cha and cha.is_dir then
				local match_key = find_unclaimed_init_tab(normalize_path(clean_p))
				if match_key ~= nil then
					claimed_init_keys[#claimed_init_keys + 1] = match_key
					if keys_equal(match_key, init_key) then
						init_was_pinned = true
					end
					if mark_tab_key_pinned_sync(match_key, clean_p, custom_name) then
						ordered_pinned[#ordered_pinned + 1] = { key = match_key, name = custom_name }
					end
				else
					local known_keys = get_tab_keys_sync()
					ya.emit("tab_create", { Url(clean_p) })
					local new_key = nil
					for _ = 1, 40 do
						ya.sleep(0.05)
						new_key = find_new_tab_key_sync(known_keys)
						if new_key ~= nil then
							break
						end
					end
					if new_key ~= nil and mark_tab_key_pinned_sync(new_key, clean_p, custom_name) then
						ordered_pinned[#ordered_pinned + 1] = { key = new_key, name = custom_name }
						created_any = true
					else
						-- Si tab_create no aparecio a tiempo, nunca fijar una pestana ajena
						add_offline_pinned_sync(clean_p, custom_name)
					end
				end
			else
				add_offline_pinned_sync(clean_p, custom_name)
			end
		end

		-- Cerrar la pestana inicial Home solo si sigue sin fijar y se restauraron pines
		if created_any and (not init_was_pinned) and norm_init ~= "" and norm_init == home then
			if close_tab_key_if_unpinned_sync(init_key) then
				for _ = 1, 20 do
					ya.sleep(0.025)
					if not get_tab_index_by_key_sync(init_key) then
						break
					end
				end
			end
		end

		-- Ubicar todas las pestanas fijadas en 1..N en el orden exacto de pestanas-fijas.toml
		if APILAR_FIJADAS_IZQUIERDA and #ordered_pinned > 0 then
			for target_pos, pinfo in ipairs(ordered_pinned) do
				move_tab_key_to_position(pinfo.key, target_pos)
			end
		end

		-- Aplicar alias persistentes a cada pestana fijada verificando su ID exacto
		for _, pinfo in ipairs(ordered_pinned) do
			if pinfo.name and pinfo.name ~= "" then
				apply_tab_rename_for_key(pinfo.key, pinfo.name)
			end
		end

		-- Enfocar la primera pestana y esperar que quede activa antes de liberar el bloqueo
		if #ordered_pinned > 0 then
			local first_key = ordered_pinned[1].key
			ya.emit("tab_switch", { 0 })
			wait_for_active_key(first_key, 12)
		end

		finish_restore_sync()
		return
	end
end

return M
