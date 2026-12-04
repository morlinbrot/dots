-- herdr-style worktree tabs.
--
-- worktree_new: open a new tab that creates and checks out a git worktree.
--
-- Run from a terminal inside a git repo. The new tab asks for a branch name (fzf over
-- existing local/remote branches, or type a new name), creates the worktree, renames the
-- tab to the branch and drops into a shell inside it.
--
--   rex do worktree_new                 -- prompt for the branch in the new tab
--   rex do worktree_new branch=feat/x   -- skip the prompt
--
-- worktree_close: remove the focused pane's worktree and close the tab. The branch is
-- kept. Refuses on uncommitted changes.
--
--   rex do worktree_close               -- refuse if the worktree is dirty
--   rex do worktree_close force=true    -- discard changes

local terminal = "com.superlogical.terminal"
local script = os.getenv("HOME") .. "/.config/rex/worktree-new.sh"

-- The terminal reports its cwd as a file:// URL (file://host/path, percent-encoded).
local function url_to_path(url)
    local path = url:gsub("^file://[^/]*", "")
    return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function block_cwd(block_id)
    local res = rex.block.call(terminal, "pwd", { block_id = block_id })
    if res == nil or res.pwd == nil then return nil end
    return url_to_path(res.pwd)
end

rex.action{
    name        = "worktree_new",
    title       = "New Worktree Tab…",
    description = "Open a tab that creates and checks out a new git worktree for the focused pane's repo.",
    category    = "Worktrees",
    keywords    = "git worktree branch herdr tab",
    args        = { branch = "string?" },
    run         = function(ctx, args)
        local cwd = ctx.block_id and block_cwd(ctx.block_id)
        if cwd == nil then error("focused pane has no known working directory", 0) end

        local r = rex.exec({ "git", "rev-parse", "--show-toplevel" }, { cwd = cwd })
        if r == nil or not r.ok then error("not a git repository: " .. cwd, 0) end
        local toplevel = r.stdout:gsub("%s+$", "")

        local argv = { script, toplevel }
        if args.branch and args.branch ~= "" then table.insert(argv, args.branch) end

        local w, err = rex.session.new_window{
            window_label = "worktree",
            layout = rex.layout.block{
                flavor  = terminal .. ".shell",
                options = { command = argv, cwd = toplevel },
            },
        }
        if err ~= nil then error(err, 0) end

        -- The new window becomes the session's active one, but the app doesn't follow
        -- on its own. Ask the app to show it when it ran the action itself (from the CLI the
        -- app only accepts actions with Remote Control turned on).
        if ctx.origin == "key" or ctx.origin == "palette" then
            pcall(rex.client.queue, "session.select", { session_id = ctx.session_id, window_id = w.window_id })
        end
        return { window_id = w.window_id }
    end,
}

local function git(cwd, ...)
    local r, err = rex.exec({ "git", ... }, { cwd = cwd })
    if r == nil then error(err, 0) end
    return r, (r.stdout:gsub("%s+$", ""))
end

rex.action{
    name        = "worktree_close",
    title       = "Close Worktree Tab",
    description = "Remove the focused pane's git worktree and close the tab. The branch is kept.",
    category    = "Worktrees",
    keywords    = "git worktree herdr tab remove delete",
    args        = { force = "boolean?" },
    run         = function(ctx, args)
        local cwd = ctx.block_id and block_cwd(ctx.block_id)
        if cwd == nil then error("focused pane has no known working directory", 0) end

        local r, out = git(cwd, "rev-parse", "--path-format=absolute",
                           "--show-toplevel", "--git-dir", "--git-common-dir")
        if not r.ok then error("not a git repository: " .. cwd, 0) end
        local toplevel, git_dir, common_dir = out:match("^(.-)\n(.-)\n(.-)$")
        if git_dir == common_dir then
            error("not a linked worktree (this is the main checkout): " .. toplevel, 0)
        end
        local main_repo = common_dir:gsub("/%.git/?$", "")

        -- `git worktree remove` refuses on uncommitted or untracked changes unless forced.
        local argv = { "worktree", "remove", toplevel }
        if args.force then table.insert(argv, 3, "--force") end
        r = git(main_repo, unpack(argv))
        if not r.ok then
            error(r.stderr:gsub("%s+$", "") .. "\n(run with force=true to discard changes)", 0)
        end

        local block = rex.session.describe_block{ block_id = ctx.block_id }
        if block and block.block and block.block.window_id then
            rex.session.close_window{ window_id = block.block.window_id }
        end

        return { removed = toplevel }
    end,
}

