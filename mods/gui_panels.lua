-- =============================================================================
--  The panels the one GUI window puts behind its tab bar, in tab order.
--
--  Both hosts push the same per-panel state — `<panel>_detached` in the shell's
--  flat key space — so they must agree on the names; the browser host and the
--  desktop host both read this list. `ui/Shell/CartTabs.qml` maps a tab index to
--  the same names and cannot read a Lua file: its `prefixOf` is the copy to keep
--  in step when a tab is added.
-- =============================================================================

return { "tuner", "teleop", "nav", "diagwin" }
