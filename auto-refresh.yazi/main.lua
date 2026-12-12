--- @since 26.5.6
--- Refresco automatico por eventos (sin tareas colgadas "1 left") y recarga total F5
--- incluyendo listado de carpetas, metricas y 3ra columna (vista previa).

local M = {}

local DEFAULT_THROTTLE = 4

local function is_cloud_or_network(path)
	if not path or path == "" then
		return false
	end
	local first_two = path:sub(1, 2):upper()
	if first_two == "\\\\" then
		return true
	end
	local env_drives = os.getenv("YAZI_CLOUD_DRIVES")
	if env_drives and env_drives ~= "" and first_two:match("^[A-Z]:$") then
		local drv = first_two:sub(1, 1)
		for token in env_drives:gmatch("[^,;%s]+") do
			if token:sub(1, 1):upper() == drv then
				return true
			end
		end
	end
	return false
end

local function can_auto_refresh()
	local active = cx and cx.active
	local cur = active and active.current
	local cwd = cur and cur.cwd
	if not cwd then
		return false, nil
	end

	local path = tostring(cwd)
	if is_cloud_or_network(path) then
		return false, nil
	end

	if active.mode and active.mode.is_visual then
		return false, nil
	end
	if _G.YAZI_CONFLICT_MODAL and _G.YAZI_CONFLICT_MODAL.active then
		return false, nil
	end
	if _G.YAZI_CREATE_MODAL and _G.YAZI_CREATE_MODAL.active then
		return false, nil
	end
	if cur.files and cur.files.filter then
		return false, nil
	end

	return true, path
end

local bump_preview_epoch = ya.sync(function()
	_G.YAZI_PREVIEW_EPOCH = (_G.YAZI_PREVIEW_EPOCH or 0) + 1
	_G.YAZI_LNK_CACHE = {}
	_G.YAZI_GLOW_CACHE = {}
	_G.YAZI_DOC_CACHE = {}
	_G.YAZI_FRESH_CHA = {}
end)

local get_refresh_targets = ya.sync(function()
	local active = cx and cx.active
	local cur = active and active.current
	local cwd = cur and cur.cwd
	local cwd_str = cwd and tostring(cwd) or ""
	local h = cur and cur.hovered
	local h_url = h and h.url or nil
	local skip = (active and active.preview and active.preview.skip) or 0

	local file_urls = {}
	local seen_hovered = false
	if cur and cur.files then
		local count = 0
		for _, f in ipairs(cur.files) do
			if count >= 250 then
				break
			end
			if f and f.url and f.cha and not f.cha.is_dir then
				file_urls[#file_urls + 1] = f.url
				count = count + 1
				if h_url and tostring(f.url) == tostring(h_url) then
					seen_hovered = true
				end
			end
		end
	end
	if h_url and not seen_hovered and h and h.cha and not h.cha.is_dir then
		file_urls[#file_urls + 1] = h_url
	end

	return cwd_str, h_url, skip, file_urls
end)

local set_fresh_cha = ya.sync(function(_, map)
	_G.YAZI_FRESH_CHA = map
	ui.render()
end)

function M.setup(st, opts)
	local throttle = (opts and tonumber(opts.throttle or opts.interval)) or DEFAULT_THROTTLE
	if throttle > 6 then
		throttle = DEFAULT_THROTTLE
	end
	st.last_refresh = st.last_refresh or {}

	local function refresh_on_event()
		local ok, path = can_auto_refresh()
		if not ok or not path then
			return
		end
		local now = os.time()
		local prev = st.last_refresh[path] or 0
		if (now - prev) >= throttle then
			st.last_refresh[path] = now
			ya.emit("refresh", {})
		end
	end

	-- Refresco silencioso al cambiar de pestana o carpeta (0 tareas en segundo plano, sin "1 left")
	ps.sub("tab", refresh_on_event)
	ps.sub("cd", function()
		_G.YAZI_FRESH_CHA = nil
		refresh_on_event()
	end)
end

function M:entry(job)
	local action = job and job.args and job.args[1] or "hard-refresh"
	if action ~= "hard-refresh" and action ~= "refresh" then
		return
	end

	-- 1. Invalidar caches de previsualizacion y accesos directos
	bump_preview_epoch()

	-- 2. Releer listado actual del sistema de archivos
	ya.emit("refresh", {})

	-- 3. Recargar metricas recursivas, colores y nombres de pestanas fijadas
	ya.emit("plugin", { "dir-stats", "silent-refresh" })
	ya.emit("plugin", { "tab-colors", "reload-silent" })
	ya.emit("plugin", { "pin-tabs", "reload-silent" })

	-- 4. Leer metadatos frescos directo desde disco (len/mtime) para evitar cache obsoleta en Windows
	local cwd_str, h_url, cur_skip, file_urls = get_refresh_targets()
	local fresh = {}
	if not is_cloud_or_network(cwd_str) and file_urls then
		for _, u in ipairs(file_urls) do
			local cha = fs.cha(u)
			if cha then
				fresh[tostring(u)] = { len = cha.len, mtime = cha.mtime }
			end
		end
	elseif h_url then
		local cha = fs.cha(h_url)
		if cha then
			fresh[tostring(h_url)] = { len = cha.len, mtime = cha.mtime }
		end
	end
	set_fresh_cha(fresh)

	-- 5. Esperar un instante para que Yazi sincronice y forzar re-render de la 3ra columna
	ya.sleep(0.05)
	if h_url then
		ya.emit("peek", { cur_skip or 0, only_if = h_url, force = true })
	end

	ya.notify({
		title = "Yazi",
		content = "Carpeta, metricas y vista previa recargadas",
		timeout = 1.6,
		level = "info",
	})
end

return M
