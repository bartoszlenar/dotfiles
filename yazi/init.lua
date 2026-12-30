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
--   header: folder path | git branch and status ........ selected, copied or cut
--   status: mode | size | name ............ permissions | percentage | position
-- The plugins are pinned in package.toml and fetched by `ya pkg install`.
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
		right = {
			-- how many files are selected, and how many are copied or cut
			section_b = { { type = "coloreds", name = "count" } },
		},
	},

	status_line = {
		left = {
			section_a = { { type = "string", name = "tab_mode" } },
			section_b = { { type = "string", name = "hovered_size" } },
			section_c = { { type = "string", name = "hovered_name" } },
		},
		right = {
			section_a = { { type = "string", name = "cursor_position" } },
			section_b = { { type = "string", name = "cursor_percentage" } },
			section_c = { { type = "coloreds", name = "permissions" } },
		},
	},
})

Root.layout, Root.build = layout, build

-- Git for the header: branch, then ahead/behind, stashes, staged (+), changed (!)
-- and untracked (?) counts. Has to come after yatline's setup.
require("yatline-githead"):setup({
	theme = catppuccin,
	branch_symbol = "\u{e0a0} ", -- the branch icon of Nerd Fonts
})