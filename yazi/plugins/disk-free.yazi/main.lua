--- Free space on the disk the current folder is on, as a component for yatline:
---   { type = "coloreds", name = "disk_free" }
--- Our own, not from `ya pkg`. The yatline-disk-usage add-on does this too, but
--- it needs GNU df (`--output`), and macOS has its own df. This reads `df -Pk`.

-- Runs in yazi's main thread: keeps the numbers and asks for a redraw.
local save = ya.sync(function(this, cwd, total, free)
	if tostring(cx.active.current.cwd) == cwd then
		this.total, this.free = total, free
		ui.render()
	end
end)

return {
	-- Call it after yatline's setup: it adds a component to yatline.
	setup = function(this)
		function Yatline.coloreds.get:disk_free()
			if not this.free then
				return nil
			end

			-- green, then yellow from 75% full and red from 90%, in the theme's colors
			local full = this.total > 0 and (this.total - this.free) / this.total or 0
			local level = full >= 0.9 and "failed" or full >= 0.75 and "total" or "success"

			-- U+F02CA is the hard disk icon of Nerd Fonts
			return { { "\u{f02ca} " .. ya.readable_size(this.free) .. " free", Yatline.config[level].fg } }
		end

		-- df runs in the background (entry below), a redraw must not wait for it
		local refresh = function()
			ya.emit("plugin", { this._id, ya.quote(tostring(cx.active.current.cwd), true) })
		end
		for _, kind in ipairs({ "cd", "tab", "move", "trash", "delete" }) do
			ps.sub(kind, refresh)
		end
	end,

	entry = function(_, job)
		local cwd = job.args[1]
		local output = Command("df")
			:arg({ "-Pk", "--", cwd })
			:stdout(Command.PIPED)
			:stderr(Command.NULL)
			:output()

		-- The last line is: filesystem, 1K blocks, used, available, capacity%, mount.
		-- Matched from the numbers on, a filesystem name can have spaces in it.
		local total, free
		if output and output.status.success then
			total, free = output.stdout:match("(%d+)%s+%d+%s+(%d+)%s+%d+%%[^\n]*\n?$")
		end

		-- nil when df failed, the component is hidden then
		save(cwd, total and tonumber(total) * 1024, free and tonumber(free) * 1024)
	end,
}
