--- @since 26.5.6
--- Previsualizador de codigo y texto con deteccion de archivos vacios

local M = {}

local EMPTY_FILE_HEADER = {
	[[▄▀█ █▀█ █▀▀ █░█ █ █░█ █▀█]],
	[[█▀█ █▀▄ █▄▄ █▀█ █ ▀▄▀ █▄█]],
}

local EMPTY_BANNER_BIG = {
	[[██╗   ██╗ █████╗  ██████╗██╗ ██████╗ ]],
	[[██║   ██║██╔══██╗██╔════╝██║██╔═══██╗]],
	[[██║   ██║███████║██║     ██║██║   ██║]],
	[[╚██╗ ██╔╝██╔══██║██║     ██║██║   ██║]],
	[[ ╚████╔╝ ██║  ██║╚██████╗██║╚██████╔╝]],
	[[  ╚═══╝  ╚═╝  ╚═╝ ╚═════╝╚═╝ ╚═════╝ ]],
}

local EMPTY_BANNER_SMALL = {
	[[█░█ ▄▀█ █▀▀ █ █▀█]],
	[[▀▄▀ █▀█ █▄▄ █ █▄█]],
}

local function render_empty_file(job)
	local area = job.area
	local use_big = (area.w >= 38)
	local banner = use_big and EMPTY_BANNER_BIG or EMPTY_BANNER_SMALL

	local lines = {}
	local total_h = #EMPTY_FILE_HEADER + #banner + 4
	local top_pad = math.max(1, math.floor((area.h - total_h) / 2))

	for _ = 1, top_pad do
		table.insert(lines, ui.Line(""))
	end

	for _, text in ipairs(EMPTY_FILE_HEADER) do
		table.insert(lines, ui.Line({
			ui.Span(text):style(ui.Style():fg("magenta"):bold())
		}))
	end

	table.insert(lines, ui.Line(""))

	for _, text in ipairs(banner) do
		table.insert(lines, ui.Line({
			ui.Span(text):style(ui.Style():fg("cyan"):bold())
		}))
	end

	table.insert(lines, ui.Line(""))
	table.insert(lines, ui.Line({
		ui.Span("  SIN CONTENIDO  ·  0 BYTES"):style(ui.Style():fg("yellow"):bold())
	}))

	ya.preview_widget(job, {
		ui.Text(lines):area(area):align(ui.Align.CENTER),
	})
end

function M:peek(job)
	if job.file.cha and job.file.cha.len == 0 then
		return render_empty_file(job)
	end

	-- Delegar al previsualizador nativo de codigo de Yazi
	return require("code"):peek(job)
end

function M:seek(job)
	return require("code"):seek(job)
end

return M
