--- @since 26.5.6
--- @sync entry
--- Salto proporcional inteligente (33% por defecto) con deteccion de frontera
--- carpetas/archivos y ajuste exacto a los extremos (nunca se queda en la penultima).

local function jump_within_block(pos, b_start, b_end, dir, percent)
	local len = b_end - b_start + 1
	if len <= 1 then
		return pos
	end

	local pct = (percent and percent > 0) and (percent / 100) or 0.33
	local step = math.max(1, math.floor(len * pct + 0.5))

	if dir == "down" then
		if pos >= b_end then
			return b_end
		end
		local target = pos + step
		-- Ajuste anti-penultima: si cae en la penultima o deja un resto pequeno, saltar directo al final exacto
		if target >= b_end - 1 or (b_end - target) < (step * 0.45) then
			return b_end
		end
		return target
	else
		if pos <= b_start then
			return b_start
		end
		local target = pos - step
		-- Ajuste anti-segunda: si cae en la segunda o deja un resto pequeno, saltar directo al inicio exacto
		if target <= b_start + 1 or (target - b_start) < (step * 0.45) then
			return b_start
		end
		return target
	end
end

local function count_leading_dirs(files)
	local n = 0
	for i = 1, #files do
		local f = files[i]
		if f and f.cha and f.cha.is_dir then
			n = n + 1
		else
			break
		end
	end
	return n
end

local function entry(_, job)
	local current = cx and cx.active and cx.active.current
	if not current or not current.files then
		return
	end

	local files = current.files
	local total = #files
	if total <= 1 then
		return
	end

	local pos = (current.cursor or 0) + 1
	if pos < 1 then pos = 1 end
	if pos > total then pos = total end

	local args = job and job.args or {}
	local percent = tonumber(args[1]) or 33
	local dir = (args[2] == "up") and "up" or "down"

	local dir_count = count_leading_dirs(files)
	local has_boundary = (dir_count > 0 and dir_count < total)

	local target = pos
	if not has_boundary then
		target = jump_within_block(pos, 1, total, dir, percent)
	else
		if dir == "down" then
			if pos <= dir_count then
				if pos == dir_count or dir_count <= 3 then
					-- Cruza limpiamente al primer archivo
					target = dir_count + 1
				else
					target = jump_within_block(pos, 1, dir_count, "down", percent)
				end
			else
				target = jump_within_block(pos, dir_count + 1, total, "down", percent)
			end
		else
			if pos >= dir_count + 1 then
				if pos == dir_count + 1 then
					-- Cruza limpiamente hacia las carpetas
					target = (dir_count <= 3) and 1 or dir_count
				else
					target = jump_within_block(pos, dir_count + 1, total, "up", percent)
				end
			else
				target = jump_within_block(pos, 1, dir_count, "up", percent)
			end
		end
	end

	local delta = target - pos
	if delta ~= 0 then
		ya.emit("arrow", { tostring(delta) })
	end
end

return { entry = entry }
