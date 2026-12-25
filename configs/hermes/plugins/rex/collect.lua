-- Runs on the Rex server (`rex -S HOST do collect.lua --json`) and returns one
-- row per terminal block: where it lives, its title, and the status records its
-- program reported (OSC 7501 — Claude Code reports these once `rex skill setup`
-- has run on that machine). One round trip instead of two CLI calls per block.
--
-- Over a network endpoint the connection must attach to a session before
-- session.view works (409 "stream is not attached"), so attach — its reply
-- carries the same view — and detach again so no viewer is left behind.
local out = {}
for _, s in ipairs(rex.call("session.list").sessions or {}) do
  local ok_attach, attached = pcall(rex.call, "session.attach", {session_id = s.session_id})
  local view = ok_attach and attached and attached.view or {}
  for _, w in ipairs(view.windows or {}) do
    for _, l in ipairs(w.layers or {}) do
      for _, b in ipairs(l.blocks or {}) do
        local row = {
          session_id = s.session_id,
          session = s.label,
          window_id = w.window_id,
          window = w.label,
          block_id = b.block_id,
          flavor = b.flavor,
        }
        local ok, st = pcall(rex.call, "block.method",
          {session_id = s.session_id, block_id = b.block_id, method = "program_status"})
        if ok and st then row.records = st.records end
        local ok2, ti = pcall(rex.call, "block.method",
          {session_id = s.session_id, block_id = b.block_id, method = "title"})
        if ok2 and ti then row.title = ti.title end
        out[#out + 1] = row
      end
    end
  end
  if ok_attach then pcall(rex.call, "session.detach", {session_id = s.session_id}) end
end
return out
