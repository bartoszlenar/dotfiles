function Linemode:size_and_mtime()
	local time = math.floor(self._file.cha.mtime or 0)
	if time == 0 then
		time = ""
	else
		time = os.date("%Y-%m-%d %H:%M:%S", time)
	end

	local size = self._file:size()
	return string.format("%s %s", size and ya.readable_size(size) or "-", time)
end

-- Header and status line by yatline, in Catppuccin Mocha.
--   header: folder path | git branch and status ..... jobs | files, selected, copied or cut
--   status: mode | size | name -> link | last commit ..... view state | file type | permissions | percentage | position
-- The yatline plugins are pinned in package.toml and fetched by `ya pkg install`.
local catppuccin = require("yatline-catppuccin"):setup("mocha")

-- yatline swaps Root.layout and Root.build for its own, to be able to move or
-- hide the lines. Its versions leave out yazi's background and tab bar, and
-- nothing is moved or hidden here, so yazi's are put back after the setup.
local layout, build = Root.layout, Root.build

require("yatline"):setup({
	theme = catppuccin,

	header_line = {
		left = {
			-- Both in section b, for its quiet background: section a is the same
			-- blue as the hovered file, and they touch when that is the first one.
			section_b = {
				-- the folder you are in, like yazi's own header. Past 60 characters
				-- the middle is cut out, so it can't run into the right side.
				{ type = "string", name = "tab_path", params = { true, 60, 28 } },
				-- from yatline-githead, set up below. Empty outside a git repo.
				{ type = "coloreds", name = "githead" },
			},
		},
		-- On the right a section lists its components from the edge inwards.
		right = {
			section_b = {
				-- how many files the folder has (how many match, while a filter or
				-- search is on), how many are selected and how many copied or cut
				{ type = "coloreds", name = "count", params = { true } },
				-- background jobs like copy and move: running, done, failed.
				-- `true` hides each number while it is 0, so idle shows nothing.
				{ type = "coloreds", name = "task_states", params = { true } },
			},
		},
	},

	status_line = {
		left = {
			section_a = { { type = "string", name = "tab_mode" } },
			section_b = { { type = "string", name = "hovered_size" } },
			-- the last `true` adds " -> target" for a symlink. The three before it
			-- are yatline's defaults for cutting a long name short, which is off.
			section_c = {
				{ type = "string", name = "hovered_name", params = { false, 24, 10, true } },
				-- from plugins/last-commit.yazi, set up below. Last on this side, so in a
				-- narrow window the right side covers it before the name.
				{ type = "string", name = "last_commit" },
			},
		},
		right = {
			section_a = { { type = "string", name = "cursor_position" } },
			section_b = { { type = "string", name = "cursor_percentage" } },
			section_c = {
				{ type = "coloreds", name = "permissions" },
				{ type = "string", name = "hovered_mime" },
				-- defined below
				{ type = "string", name = "view_state" },
			},
		},
	},
})

Root.layout, Root.build = layout, build

-- What changes which files you see, and in what order: hidden files on, a filter,
-- a sort other than the one in yazi.toml. Empty when there is nothing unusual.
function Yatline.string.get:view_state()
	local pref, filter, parts = cx.active.pref, cx.active.current.files.filter, {}
	if pref.show_hidden then
		parts[#parts + 1] = "hidden"
	end
	if filter then
		parts[#parts + 1] = "filter: " .. tostring(filter)
	end
	if pref.sort_by ~= rt.mgr.sort_by or pref.sort_reverse ~= rt.mgr.sort_reverse then
		parts[#parts + 1] = pref.sort_by .. (pref.sort_reverse and " ↓" or " ↑")
	end
	return table.concat(parts, ", ")
end

-- Git for the header: branch, then ahead/behind, stashes, staged (+), changed (!)
-- and untracked (?) counts. Has to come after yatline's setup.
require("yatline-githead"):setup({
	theme = catppuccin,
	branch_symbol = "\u{e0a0} ", -- the branch icon of Nerd Fonts
})

-- Last commit of the hovered file. Our own plugin, it is in this repo.
require("last-commit"):setup()
