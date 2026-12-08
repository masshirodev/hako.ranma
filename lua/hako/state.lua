-- What hako knows in this configuration: one table, shared by its modules.
-- It starts over on every reload, as ranma's Lua does; what must outlive
-- that (update counts, the last check, a task's failure) is in
-- ranma.store("hako").
return {
  plugins = {},
  by_name = {},
  spec_errors = {},
  imports = {},
  lock = {},
  -- name -> what its task is doing now: { task, frac, since, tail }.
  tasks = {},
  -- The jobs waiting and running, in order (ops' queue): { name, op, p,
  -- status = "queued" | "running" | "cancelling", handle, batch }.
  queue = {},
  -- The run going now (from the first job queued to the queue emptying):
  -- { op, started, done, failed, cancelled, dropped, changed }, or nil.
  run = nil,
  -- Whether hako holds ranma's reloads (ranma.hold_reload).
  held = false,
}
