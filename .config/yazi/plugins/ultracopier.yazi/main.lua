--- @since 26.9.1
-- Paste yanked files through Ultracopier (copy or cut) when explicitly invoked.

local context = ya.sync(function()
	local cwd = cx.active.current.cwd
	local yanked = {}
	for _, f in pairs(cx.yanked) do
		if type(f) ~= "boolean" then
			yanked[#yanked + 1] = tostring(f.url or f)
		end
	end
	return {
		cwd = tostring(cwd.spec.is_search and cwd.path or cwd),
		yanked = yanked,
		cut = cx.yanked.is_cut,
	}
end)

local function notify(content, level)
	ya.notify { title = "Ultracopier", content = content, level = level or "info", timeout = 4 }
end

return {
	entry = function()
		local ctx = context()
		local sources, cut = ctx.yanked, ctx.cut
		if #sources == 0 then
			return notify("No yanked files", "warn")
		end

		-- yazi kills Command children when a plugin returns; `shell --orphan` detaches.
		local argv = { "ultracopier", cut and "mv" or "cp" }
		for _, path in ipairs(sources) do
			argv[#argv + 1] = ya.quote(path)
		end
		argv[#argv + 1] = ya.quote(ctx.cwd)
		ya.emit("shell", { table.concat(argv, " "), orphan = true })
		notify(string.format("%s %d item(s) via Ultracopier", cut and "Moving" or "Copying", #sources))
		if cut then
			ya.emit("unyank", {})
		end
	end,
}
