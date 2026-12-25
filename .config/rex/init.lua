-- NOTE:
-- - Session > Window > Block
--   - Session: Attach/Detachできる単位. ホストごと.
--   - Window:  Tab.
--   - Block:   Pane.

-- Send the prefix key itself to the program
rex.bind("ctrl+t>ctrl+t", "pane.send_key", { key = "ctrl+t" })

-- Config
rex.bind("ctrl+t>r", "client.config.reload")

-- Repeat mode (tmux bind -r): ctrl+t then ctrl+r enters, enter or escape leaves
rex.mode("repeat", { exclusive = true })
rex.bind("ctrl+t>ctrl+r", "client.mode.enter", { name = "repeat" })
rex.bind("repeat/enter", "client.mode.exit")
rex.bind("repeat/escape", "client.mode.exit")

-- Tabs
rex.bind("ctrl+t>n", "client.tab.new")
rex.bind("ctrl+t>shift+[", "client.tab.previous")
rex.bind("repeat/shift+[", "client.tab.previous")
rex.bind("ctrl+t>shift+]", "client.tab.next")
rex.bind("repeat/shift+]", "client.tab.next")

-- Split panes
rex.bind("ctrl+t>-", "pane.split", { direction = "down" })
rex.bind("ctrl+t>shift+\\", "pane.split", { direction = "right" })

-- Focus panes
rex.bind("ctrl+t>k", "pane.focus", { direction = "up" })
rex.bind("ctrl+t>j", "pane.focus", { direction = "down" })
rex.bind("ctrl+t>h", "pane.focus", { direction = "left" })
rex.bind("ctrl+t>l", "pane.focus", { direction = "right" })

-- Resize panes
-- prefix 後の 1 回目でリサイズして repeat モードに入る. 以降は shift+矢印の連打でもリサイズが続く (enter / escape で抜ける)
rex.action{
  name  = "pane_resize_repeat",
  title = "Resize Pane and Enter Repeat Mode",
  args  = { direction = "string" },
  run   = function(ctx, args)
    rex.client.queue("pane.resize", { direction = args.direction })
    rex.client.queue("client.mode.enter", { name = "repeat" })
  end,
}

for _, d in ipairs({ "up", "down", "left", "right" }) do
  rex.bind("ctrl+t>shift+" .. d, "pane_resize_repeat", { direction = d })
  rex.bind("repeat/shift+" .. d, "pane.resize", { direction = d })
end
