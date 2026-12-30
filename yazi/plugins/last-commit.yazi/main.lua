--- The last commit that touched the hovered file or folder, as a component for yatline:
---   { type = "string", name = "last_commit" }
--- Empty outside a git repo and for files git doesn't track.
--- Our own, not from `ya pkg`.

-- The sync functions run in yazi's main thread, the only place that knows what is hovered.
local is_hovered = ya.sync(function(_, path)
	local hovered = cx.active.current.hovered
	return hovered ~= nil and tostring(hovered.path) == path
end)

local save = ya.sync(function(this, path, text)
	this.path, this.text = path, text
	ui.render()
end)

return {
	-- Call it after yatline's setup: it adds a component to yatline.
	setup = function(this)
		function Yatline.string.get:last_commit()
			local hovered = cx.active.current.hovered
			-- while git runs for a new file, don't show the previous file's commit
			return hovered and tostring(hovered.path) == this.path and this.text or ""
		end

		-- git runs in the background (entry below), a redraw must not wait for it
		local refresh = function()
			local hovered = cx.active.current.hovered
			if hovered then
				ya.emit("plugin", { this._id, ya.quote(tostring(hovered.path), true) })
			end
		end
		ps.sub("hover", refresh)
		ps.sub("tab", refresh)
	end,

	entry = function(_, job)
		local path = job.args[1]

		-- Scrolling hovers a lot of files, so git runs only for the one you stop at.
		if not is_hovered(path) then
			return
		end
		ya.sleep(0.15)
		if not is_hovered(path) then
			return
		end

		local dir, name = path:match("^(.*/)([^/]+)$")
		if not dir then
			return
		end

		local output = Command("git")
			-- literal: a name with * or [ in it is not a pattern
			:arg({ "--literal-pathspecs", "log", "-1", "--format=%cr · %<(50,trunc)%s", "--", name })
			:cwd(dir)
			:stdout(Command.PIPED)
			:stderr(Command.NULL)
			:output()

		local text = output and output.status.success and output.stdout:gsub("%s+$", "") or ""
		save(path, text)
	end,
}
