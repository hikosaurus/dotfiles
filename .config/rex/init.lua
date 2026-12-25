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
rex.bind("ctrl+t>shift+up", "pane.resize", { direction = "up" })
rex.bind("repeat/shift+up", "pane.resize", { direction = "up" })
rex.bind("ctrl+t>shift+down", "pane.resize", { direction = "down" })
rex.bind("repeat/shift+down", "pane.resize", { direction = "down" })
rex.bind("ctrl+t>shift+right", "pane.resize", { direction = "right" })
rex.bind("repeat/shift+right", "pane.resize", { direction = "right" })
rex.bind("ctrl+t>shift+left", "pane.resize", { direction = "left" })
rex.bind("repeat/shift+left", "pane.resize", { direction = "left" })

