/-!
# Timely: a value that arrived in time, or a timeout

`Timely α` is the shape of a deadline: either the attempt hit its limit
(`timeout`), or a value of type `α` arrived in time (`timely`). Same shape
as `Option`, with a named empty arm for a missed limit.

Wall-clock samples stay out of this type: a dirty oracle under load chooses
the arm; the value carries only the judgment.
-/

/-- A value that arrived in time, or a timeout. -/
inductive Timely (α : Type u) where
  | timeout
  | timely (val : α)
  deriving Repr, DecidableEq
