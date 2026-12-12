--- @since 26.5.6
--- Plugin smart-create: Creación inteligente centrada con tarjeta visual en vivo
--- Comportamiento:
--- - Sin extensión y sin barra -> Crea carpeta por defecto
--- - Con barra al final (/ o \) -> Crea carpeta
--- - Con extensión (.md, .mp3, .txt, etc.) -> Crea archivo regular

local get_cwd = ya.sync(function()
	if cx and cx.active and cx.active.current and cx.active.current.cwd then
		return tostring(cx.active.current.cwd)
	end
	return nil
end)

local update_create_card = ya.sync(function(_, data)
	_G.YAZI_CREATE_MODAL = data
	if ui and ui.render then
		ui.render()
	else
		ya.render()
	end
end)

local close_create_card = ya.sync(function()
	if _G.YAZI_CREATE_MODAL then
		_G.YAZI_CREATE_MODAL = nil
		if ui and ui.render then
			ui.render()
		else
			ya.render()
		end
	end
end)

local function classify_input(raw)
	local input = (raw or ""):match("^%s*(.-)%s*$")
	if input == "" or input == "." or input == ".." then
		return {
			empty = true,
			is_dir = true,
			has_nested = false,
			clean = "",
			item_name = "",
		}
	end

	local clean = input:gsub("\\", "/")
	local ends_with_slash = clean:sub(-1) == "/"
	local item_name = clean:match("([^/]+)/?$") or clean
	local has_extension = item_name:match("%.[a-zA-Z0-9_-]+$") ~= nil
	local is_dir = ends_with_slash or (not has_extension)
	local has_nested = clean:gsub("/+$", ""):find("/", 1, true) ~= nil

	return {
		empty = false,
		is_dir = is_dir,
		has_nested = has_nested,
		clean = clean,
		item_name = item_name,
	}
end

local function build_card_state(cwd, raw)
	local info = classify_input(raw)
	return {
		active = true,
		empty = info.empty,
		is_dir = info.is_dir,
		has_nested = info.has_nested,
		clean = info.clean,
		item_name = info.item_name,
		cwd = cwd or "",
	}
end

return {
	entry = function()
		local cwd = get_cwd()
		if not cwd then
			return
		end

		update_create_card(build_card_state(cwd, ""))

		local input_rx = ya.input({
			title = " 󰝰 Crear nuevo elemento ",
			pos = { "center", w = 64 },
			realtime = true,
			debounce = 0.02,
		})

		local final_value = nil
		while true do
			local value, event = input_rx:recv()
			if event == 3 then
				update_create_card(build_card_state(cwd, value or ""))
			elseif event == 1 then
				final_value = value
				break
			else
				close_create_card()
				return
			end
		end

		close_create_card()

		if not final_value then
			return
		end

		local info = classify_input(final_value)
		if info.empty or info.item_name == "" then
			return
		end

		-- Construcción de la ruta absoluta normalizada
		local full_path
		if info.clean:match("^%a:[/\\]") or info.clean:match("^/") then
			full_path = info.clean
		else
			full_path = cwd:gsub("[/\\]+$", "") .. "/" .. info.clean
		end

		if info.is_dir then
			full_path = full_path:gsub("/+$", "")
			local target_url = Url(full_path)
			local ok, err = fs.create("dir_all", target_url)
			if not ok then
				ya.notify({
					title = "Smart Create",
					content = "No se pudo crear la carpeta: " .. tostring(err),
					level = "error",
					timeout = 4,
				})
				return
			end
		else
			-- Asegurar directorios padres si la ruta contiene subcarpetas
			local parent_dir = full_path:match("^(.-)/[^/]+$")
			if parent_dir and parent_dir ~= "" then
				fs.create("dir_all", Url(parent_dir))
			end

			local target_url = Url(full_path)
			local cha = fs.cha(target_url)
			if cha then
				ya.notify({
					title = "Smart Create",
					content = "El archivo ya existe: " .. info.item_name,
					level = "warn",
					timeout = 3,
				})
				ya.emit("reveal", { full_path })
				return
			end

			local ok, err = fs.write(target_url, "")
			if not ok then
				ya.notify({
					title = "Smart Create",
					content = "No se pudo crear el archivo: " .. tostring(err),
					level = "error",
					timeout = 4,
				})
				return
			end
		end

		-- Enfocar y seleccionar el nuevo elemento en Yazi
		ya.emit("reveal", { full_path })
		ya.emit("plugin", { "dir-stats", "silent-refresh" })
	end,
}
