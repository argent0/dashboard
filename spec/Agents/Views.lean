import Agents.Hub

/-!
Each role's state is a view of the hub: a function of its status. Each
role's part in a legal push is its own steps between the view before and
the view after (`Peer`, or `Present` for the planner, who is there from
the start), and `Hub.project` chains the parts along the log. So every
legal log is, for every role, a run of its own machine (`Goal.worker`,
`Goal.foreman`, `Goal.planner`, `Goal.architect`): the check is that each
part type-checks, for every push, once. At every status at most one role
acts, the one whose turn it is (`Status.one_acts`), so a push wakes at most
one role.
-/
namespace HubLog
open Kernel

variable (lim : Limits) (o : Oracles)

-- The views ------------------------------------------------------------------

def Phase.worker (s : Spent) : Phase → Option Worker.State
  | .posting _ (some (w, m)) | .doubting _ _ (some (w, m)) => some (.awaiting w.job s.rounds m)
  | .serving w => some (.build w.job s.rounds)
  | .asking w k => some (.awaiting w.job s.rounds k.held)
  | .deciding w _ _ _ | .resolving w _ _ _ _ => some (.submit w.job s.rounds)
  | .stopping _ _ c true => some (.dropped c)
  | .landed _ => some .accepted
  | .dropped _ _ _ (some c) => some (.dropped c)
  | .awaiting | .settled _ | .designing .. | .abandoned _ | .posting _ none | .doubting _ _ none
  | .stopping _ _ _ false | .dropped _ _ _ none => none

def Phase.foreman (s : Spent) : Phase → Option Foreman.State
  | .posting p _ => some (.toPost ⟨p, s.rounds⟩)
  | .serving w | .deciding w .. | .resolving w .. => some (.posted w.assignment w.job.prompt)
  | .asking w k => some (.owing w.assignment w.job.prompt k)
  | .doubting a why _ => some (.unsure a why)
  | .stopping a pr _ _ => some (.posted a pr)
  | .landed _ => some .accepted
  | .dropped _ c _ _ => some (.dropped c)
  | .awaiting | .settled _ | .designing .. | .abandoned _ => none

def Status.planner (g : Planner.Goal) (st : Status) : Planner.State :=
  match st.phase with
  | .awaiting => .awaiting g
  | .settled r => .settled g r
  | .designing what prior => .designing g what prior
  | .abandoned why => .abandoned g why
  | .posting p _ => .running g p
  | .serving w | .asking w _ => .running g w.job.plan
  | .deciding w t _ _ => .advised g w.job.plan (.recommend t)
  | .doubting a why _ => .advised g a.plan (.doubt why)
  | .stopping a _ c _ => .advised g a.plan (.stopped c)
  | .resolving w paths .. => .advised g w.job.plan (.conflict paths)
  | .landed p => .landed p
  | .dropped p c why _ => .dropped g p c why

/-- The architect's end a closed consult records. -/
def _root_.Planner.Consult.final : Planner.Consult → Architect.State
  | .done w (.changed rev) => .changed (.need w) rev
  | .done w .same => .same (.need w)
  | .limited w r => .refused (.need w) r

def Phase.asked (n : Nat) : Phase → Option Architect.State
  | .designing what _ => some (.asked (.need what) n)
  | .awaiting | .settled _ | .abandoned _ | .posting .. | .serving _ | .asking .. | .deciding ..
  | .doubting .. | .stopping .. | .resolving .. | .landed _ | .dropped .. => none

/-- The architect of question `k`, the `k`-th need of the goal: its end
once the consult closed, its work while the hub designs it, absent before. -/
def Status.architect (k : Nat) (st : Status) : Option Architect.State :=
  match st.answers[k]? with
  | some a => some a.final
  | none => if k = st.answers.length then st.phase.asked st.spent.refusals else none

-- The parts ------------------------------------------------------------------

macro "branch " h:ident " : " e:term : tactic =>
  `(tactic| by_cases $h : $e <;> simp only [$h:ident, ↓reduceIte])

/-- The strikes left for `r` after one more. -/
abbrev left (s : Spent) (r : Reason) : Nat := lim.strike r - (s.strikes.get r + 1)

/-- The worker's part in each legal push. -/
def workerPart (h : Allowed lim o ph s m hd p) (ok : Ok ph s m) :
    Worker.machine.Peer (ph.worker s)
      ((ph.next lim o s m p).worker (s.add o ph m p)) := by
  cases h with
  | ask | askAgain | plan | abandon | abandonSettled | same => exact .inr ⟨rfl⟩
  | propose rev =>
    exact .inr ⟨by
      simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal]
      cases o.archOk rev <;> dsimp only <;> (try split) <;> (try split) <;> rfl⟩
  | @post p held s m hd rev =>
    simp only [Phase.next, Spent.add, Spent.spend]
    rcases hr : Commit.refusal o rev .post with _ | r <;> dsimp only
    · rcases held with _ | ⟨w, mv⟩
      · exact .inl ⟨by simp [Machine.isStart, Worker.Live.isStart, ok.rounds rfl]⟩
      · exact .inl (Steps.one (.reply (.restarted ⟨p, rev, m, o.failing rev, w.job.notes, o.checks rev⟩)))
    · simp only [strike]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · rcases held with _ | ⟨w, mv⟩
        · exact .inr ⟨rfl⟩
        · exact .inl (Steps.one (.reply (.dropped (.strikes r))))
  | @postUnsure p held s m hd rev why => rcases held with _ | ⟨w, mv⟩ <;> exact .inr ⟨rfl⟩
  | @submit w s m hd c rev hc _ hs =>
    simp only [Phase.next, Spent.add, Spent.spend, hc]
    rcases hr : Commit.refusal o rev .submit with _ | r <;> dsimp only
    · exact .inl (Steps.one .submit)
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inl (Steps.two .submit (.submitAnswer (.refused r (left lim s r))))
      · exact .inl (Steps.two .submit (.submitAnswer (.dropped (.strikes r))))
  | @contest w s m hd rev t why =>
    simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, Work.stop]
    branch hl : s.contests + 1 ≤ lim.contestRounds
    · exact .inl (Steps.one (.contest t why))
    · exact .inl (Steps.two (.contest t why) (.contestAnswer (.dropped .contestRounds)))
  | @sendBack w n sub s m hd note =>
    simp only [Phase.next, Spent.add, Spent.spend]
    rcases hr : Commit.refusal o note .sendBack with _ | r <;> dsimp only
    · simp only [Work.stop]
      branch hl : s.rounds + 1 ≤ lim.reviewRounds
      · exact .inl (Steps.one (.submitAnswer (.sentBack note (o.failing note))))
      · exact .inl (Steps.one (.submitAnswer (.dropped .reviewRounds)))
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.submitAnswer (.dropped (.strikes r))))
  | recommend | trim => exact .inr ⟨rfl⟩
  | @askUnsure w k s m hd rev why => cases k <;> exact .inr ⟨rfl⟩
  | @reply w n t why s m hd rev =>
    simp only [Phase.next, Spent.add, Spent.spend]
    rcases hr : Commit.refusal o rev .reply with _ | r <;> dsimp only
    · exact .inl (Steps.one (.contestAnswer (.replied rev)))
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.reply (.dropped (.strikes r))))
  | @«continue» a why held s m hd rev p hs hl => rcases held with _ | ⟨w, mv⟩ <;> exact .inr ⟨rfl⟩
  | @accept w t tip sub s m hd _ =>
    simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, land, Spent.land, Phase.landing,
      Phase.base]
    rcases hm : o.merge m tip with m' | paths <;> dsimp only
    · branch hf : o.failing m' = []
      · exact .inl (Steps.one (.submitAnswer .accepted))
      · branch hb : w.job.base = m
        · simp only [strike, Work.stop]
          branch hl : s.strikes.get .suite + 1 < lim.strike .suite
          · exact .inl (Steps.one (.submitAnswer (.merged m (o.failing m') (some (left lim s .suite)))))
          · exact .inl (Steps.one (.submitAnswer (.dropped (.strikes .suite))))
        · exact .inl (Steps.one (.submitAnswer (.merged m (o.failing m') none)))
    · simp only [Work.stop]
      branch hl : s.conflicts + 1 ≤ lim.conflicts
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.submitAnswer (.dropped .conflicts)))
  | @resolve w paths sub tip onto s m hd rev =>
    simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, land, Spent.land, Phase.landing,
      Phase.base]
    rcases hm : o.merge m rev with m' | paths' <;> dsimp only
    · branch hf : o.failing m' = []
      · exact .inl (Steps.one (.submitAnswer .accepted))
      · branch hb : w.job.base = m
        · simp only [strike, Work.stop]
          branch hl : s.strikes.get .suite + 1 < lim.strike .suite
          · exact .inl (Steps.one (.submitAnswer (.merged m (o.failing m') (some (left lim s .suite)))))
          · exact .inl (Steps.one (.submitAnswer (.dropped (.strikes .suite))))
        · exact .inl (Steps.one (.submitAnswer (.merged m (o.failing m') none)))
    · simp only [Work.stop]
      branch hl : s.conflicts + 1 ≤ lim.conflicts
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.submitAnswer (.dropped .conflicts)))
  | @drop ph s m hd rev why hdrop =>
    cases ph with
    | deciding | resolving => exact .inl (Steps.one (.submitAnswer (.dropped .retired)))
    | doubting a w held =>
      rcases held with _ | ⟨w, mv⟩
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.reply (.dropped .retired)))
    | stopping a pr c wk => cases wk <;> exact .inr ⟨rfl⟩
    | _ => simp [Phase.awaitsPlanner] at hdrop

/-- The foreman's part in each legal push. -/
def foremanPart (h : Allowed lim o ph s m hd p) :
    Foreman.machine.Peer (ph.foreman s)
      ((ph.next lim o s m p).foreman (s.add o ph m p)) := by
  cases h with
  | ask | askAgain | abandon | abandonSettled | same => exact .inr ⟨rfl⟩
  | plan => exact .inl ⟨rfl⟩
  | propose rev =>
    exact .inr ⟨by
      simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal]
      cases o.archOk rev <;> dsimp only <;> (try split) <;> (try split) <;> rfl⟩
  | @post p held s m hd rev =>
    simp only [Phase.next, Spent.add, Spent.spend]
    rcases hr : Commit.refusal o rev .post with _ | r <;> dsimp only
    · exact .inl (Steps.one (.post rev))
    · simp only [strike]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inl (Steps.two (.post rev) (.repost ⟨p, s.rounds⟩))
      · exact .inl (Steps.one (.post rev))
  | postUnsure rev why => exact .inl (Steps.one (.postUnsure why))
  | @submit w s m hd c rev hc =>
    simp only [Phase.next, Spent.add, Spent.spend, hc]
    rcases hr : Commit.refusal o rev .submit with _ | r <;> dsimp only
    · exact .inl (Steps.one (.asked (.review s.rounds c)))
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r <;> exact .inr ⟨rfl⟩
  | @contest w s m hd rev t why =>
    simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, Work.stop]
    branch hl : s.contests + 1 ≤ lim.contestRounds
    · exact .inl (Steps.one (.asked (.contest s.rounds t why)))
    · exact .inr ⟨rfl⟩
  | @sendBack w n sub s m hd note =>
    simp only [Phase.next, Spent.add, Spent.spend]
    rcases hr : Commit.refusal o note .sendBack with _ | r <;> dsimp only
    · simp only [Work.stop]
      branch hl : s.rounds + 1 ≤ lim.reviewRounds <;>
        exact .inl (Steps.one (.respond (.sentBack note)))
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inl (Steps.two (.respond (.sentBack note)) (.asked (.review n sub)))
      · exact .inl (Steps.one (.respond (.sentBack note)))
  | recommend rev t => exact .inl (Steps.one (.respond (.recommend t)))
  | @reply w n t why s m hd rev =>
    simp only [Phase.next, Spent.add, Spent.spend]
    rcases hr : Commit.refusal o rev .reply with _ | r <;> dsimp only
    · exact .inl (Steps.one (.respond (.replied rev)))
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inl (Steps.two (.respond (.replied rev)) (.asked (.contest n t why)))
      · exact .inl (Steps.one (.respond (.replied rev)))
  | @askUnsure w k s m hd rev why => cases k <;> exact .inl (Steps.one (.respond (.unsure why)))
  | trim => exact .inr ⟨rfl⟩
  | @«continue» a why held s m hd rev p hs hl => exact .inl (Steps.one (.revised ⟨p, s.rounds⟩))
  | @accept w t tip sub s m hd _ =>
    simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, land, Spent.land,
      Phase.landing]
    rcases hm : o.merge m tip with m' | paths <;> dsimp only
    · branch hf : o.failing m' = []
      · exact .inl (Steps.one .accept)
      · simp only [strike, Work.stop]
        (repeat' split) <;> exact .inr ⟨rfl⟩
    · simp only [Work.stop]
      branch hl : s.conflicts + 1 ≤ lim.conflicts <;> exact .inr ⟨rfl⟩
  | @resolve w paths sub tip onto s m hd rev =>
    simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, land, Spent.land,
      Phase.landing]
    rcases hm : o.merge m rev with m' | paths' <;> dsimp only
    · branch hf : o.failing m' = []
      · exact .inl (Steps.one .accept)
      · simp only [strike, Work.stop]
        (repeat' split) <;> exact .inr ⟨rfl⟩
    · simp only [Work.stop]
      branch hl : s.conflicts + 1 ≤ lim.conflicts <;> exact .inr ⟨rfl⟩
  | @drop ph s m hd rev why hdrop =>
    cases ph with
    | deciding | resolving | doubting => exact .inl (Steps.one (.drop .retired rfl))
    | stopping a pr c wk => exact .inl (Steps.one (.drop c rfl))
    | _ => simp [Phase.awaitsPlanner] at hdrop

/-- The planner's part in each legal push. The consult log is unused here:
the planner view reads only the phase. -/
def plannerPart (g : Planner.Goal) (h : Allowed lim o ph s m hd p) :
    Planner.machine.Present (Status.planner g ⟨ph, [], m, hd, s⟩)
      ((Status.next lim o ⟨ph, [], m, hd, s⟩ p).planner g) := by
  cases h with
  | ask rev what => exact .inl (Steps.one (.need what))
  | askAgain rev what => exact .inl (Steps.one (.needAgain what))
  | plan rev p => exact .inl (Steps.one (.plan p))
  | abandon rev why => exact .inl (Steps.one (.abandon why))
  | abandonSettled rev why => exact .inl (Steps.one (.abandonSettled why))
  | @propose what prior s m hd rev =>
    simp only [Status.next, Phase.next, answer?]
    rcases ha : o.archOk rev with r | u <;> dsimp only
    · branch hl : s.refusals + 1 < lim.proposals
      · exact .inr ⟨rfl⟩
      · cases prior with
        | none => exact .inl (Steps.one (.limited r))
        | some resp => exact .inl (Steps.one (.limitedKeep r))
    · exact .inl (Steps.one (.changed rev))
  | same rev => exact .inl (Steps.one .same)
  | @post p held s m hd rev =>
    simp only [Status.next, Phase.next]
    rcases hr : Commit.refusal o rev .post with _ | r <;> dsimp only
    · exact .inr ⟨rfl⟩
    · simp only [strike]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.report (.stopped (.strikes r)) rfl))
  | postUnsure rev why => exact .inl (Steps.one (.report (.doubt why) rfl))
  | @submit w s m hd c rev hc =>
    simp only [Status.next, Phase.next, hc]
    rcases hr : Commit.refusal o rev .submit with _ | r <;> dsimp only
    · exact .inr ⟨rfl⟩
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.report (.stopped (.strikes r)) rfl))
  | @contest w s m hd rev t why =>
    simp only [Status.next, Phase.next, Work.stop]
    branch hl : s.contests + 1 ≤ lim.contestRounds
    · exact .inr ⟨rfl⟩
    · exact .inl (Steps.one (.report (.stopped .contestRounds) rfl))
  | @sendBack w n sub s m hd note =>
    simp only [Status.next, Phase.next]
    rcases hr : Commit.refusal o note .sendBack with _ | r <;> dsimp only
    · simp only [Work.stop]
      branch hl : s.rounds + 1 ≤ lim.reviewRounds
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.report (.stopped .reviewRounds) rfl))
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.report (.stopped (.strikes r)) rfl))
  | recommend rev t => exact .inl (Steps.one (.report (.recommend t) rfl))
  | @reply w n t why s m hd rev =>
    simp only [Status.next, Phase.next]
    rcases hr : Commit.refusal o rev .reply with _ | r <;> dsimp only
    · exact .inr ⟨rfl⟩
    · simp only [strike, Work.stop]
      branch hl : s.strikes.get r + 1 < lim.strike r
      · exact .inr ⟨rfl⟩
      · exact .inl (Steps.one (.report (.stopped (.strikes r)) rfl))
  | @askUnsure w k s m hd rev why => cases k <;> exact .inl (Steps.one (.report (.doubt why) rfl))
  | trim rev ht => exact .inl (Steps.one (.decide (.trim rev ht)))
  | «continue» rev p => exact .inl (Steps.one (.decide (.continue p)))
  | @accept w t tip sub s m hd rev =>
    simp only [Status.next, Phase.next, land]
    rcases hm : o.merge m tip with m' | paths <;> dsimp only
    · branch hf : o.failing m' = []
      · exact .inl (Steps.two (.decide .accept) .land)
      · branch hb : w.job.base = m
        · simp only [strike, Work.stop]
          branch hl : s.strikes.get .suite + 1 < lim.strike .suite
          · exact .inl (Steps.two (.decide .accept) .reopened)
          · exact .inl (.mk (.decide .accept)
              (.two .reopened (.report (.stopped (.strikes .suite)) rfl)))
        · exact .inl (Steps.two (.decide .accept) .reopened)
    · simp only [Work.stop]
      branch hl : s.conflicts + 1 ≤ lim.conflicts
      · exact .inl (Steps.two (.decide .accept) (.conflict paths))
      · exact .inl (.mk (.decide .accept) (.two .reopened (.report (.stopped .conflicts) rfl)))
  | @resolve w paths sub tip onto s m hd rev =>
    simp only [Status.next, Phase.next, land]
    rcases hm : o.merge m rev with m' | paths' <;> dsimp only
    · branch hf : o.failing m' = []
      · exact .inl (Steps.two (.decide (.resolve rev)) .land)
      · branch hb : w.job.base = m
        · simp only [strike, Work.stop]
          branch hl : s.strikes.get .suite + 1 < lim.strike .suite
          · exact .inl (Steps.two (.decide (.resolve rev)) .reopened)
          · exact .inl (.mk (.decide (.resolve rev))
              (.two .reopened (.report (.stopped (.strikes .suite)) rfl)))
        · exact .inl (Steps.two (.decide (.resolve rev)) .reopened)
    · simp only [Work.stop]
      branch hl : s.conflicts + 1 ≤ lim.conflicts
      · exact .inl (Steps.two (.decide (.resolve rev)) (.conflict paths'))
      · exact .inl (.mk (.decide (.resolve rev)) (.two .reopened (.report (.stopped .conflicts) rfl)))
  | @drop ph s m hd rev why hdrop =>
    cases ph with
    | deciding | resolving | doubting | stopping => exact .inl (Steps.one (.decide (.drop why)))
    | _ => simp [Phase.awaitsPlanner] at hdrop

/-- Question `k` reads the same before and after a push that answers
nothing, from a phase that designs nothing, into one that designs nothing. -/
theorem architect_holds {s s' : Spent} {k : Nat} {ans : List Planner.Consult} {ph ph' : Phase}
    {m m' hd hd' : Revision} (h : ph.asked s.refusals = none) (h' : ph'.asked s'.refusals = none) :
    Status.architect k ⟨ph', ans, m', hd', s'⟩ = Status.architect k ⟨ph, ans, m, hd, s⟩ := by
  simp only [Status.architect, h, h']

/-- Question `k`'s view, when it is the one the hub designs. -/
theorem architect_at {s : Spent} {ans : List Planner.Consult} {ph : Phase} {m hd : Revision} :
    Status.architect ans.length ⟨ph, ans, m, hd, s⟩ = ph.asked s.refusals := by
  simp [Status.architect]

/-- Question `k`'s view, once a consult `x` closed. -/
theorem architect_answered {s : Spent} {ans : List Planner.Consult} {ph : Phase} {m hd : Revision}
    {x} : Status.architect ans.length ⟨ph, ans ++ [x], m, hd, s⟩ = some x.final := by
  simp [Status.architect]

/-- Any other question reads the same while the answers stay. -/
theorem architect_same {s s' : Spent} {k : Nat} {ans : List Planner.Consult} {ph ph' : Phase}
    {m m' hd hd' : Revision} (hk : k ≠ ans.length) :
    Status.architect k ⟨ph', ans, m', hd', s'⟩ = Status.architect k ⟨ph, ans, m, hd, s⟩ := by
  simp [Status.architect, hk]

/-- Any other question reads the same when the hub records a consult for
this one, and no question is designed after it. -/
theorem architect_append {s s' : Spent} {k : Nat} {ans : List Planner.Consult} {ph ph' : Phase}
    {m m' hd hd' : Revision} {x} (hk : k ≠ ans.length) (h' : ph'.asked s'.refusals = none) :
    Status.architect k ⟨ph', ans ++ [x], m', hd', s'⟩ = Status.architect k ⟨ph, ans, m, hd, s⟩ := by
  rcases Nat.lt_or_gt_of_ne hk with hk | hk
  · simp [Status.architect, List.getElem?_append_left hk, List.getElem?_eq_getElem hk]
  · have h1 : (ans ++ [x])[k]? = none := List.getElem?_eq_none (by simp; omega)
    have h2 : ans[k]? = none := List.getElem?_eq_none (by omega)
    simp only [Status.architect, h1, h2, h', Nat.ne_of_gt hk, ↓reduceIte]
    split <;> rfl

/-- The architect of question `k`'s part in each legal push. -/
def architectPart (k : Nat) (ans : List Planner.Consult) (h : Allowed lim o ph s m hd p) :
    (Architect.machine lim.proposals).Peer
      (Status.architect k ⟨ph, ans, m, hd, s⟩)
      (Status.architect k (Status.next lim o ⟨ph, ans, m, hd, s⟩ p)) := by
  cases h with
  | @ask s m hd rev what hl =>
    simp only [Status.next, answer?, Phase.next, Spent.add, Spent.spend, Commit.refusal]
    by_cases hk : k = ans.length
    · subst hk; rw [architect_at, architect_at]; exact .inl ⟨rfl⟩
    · exact .inr ⟨architect_same hk⟩
  | @askAgain r s m hd rev what hl =>
    simp only [Status.next, answer?, Phase.next, Spent.add, Spent.spend, Commit.refusal]
    by_cases hk : k = ans.length
    · subst hk; rw [architect_at, architect_at]; exact .inl ⟨rfl⟩
    · exact .inr ⟨architect_same hk⟩
  | @propose what prior s m hd rev =>
    simp only [Status.next, answer?, Phase.next, Spent.add, Spent.spend, Commit.refusal]
    rcases ha : o.archOk rev with r | u <;> dsimp only
    · branch hl : s.refusals + 1 < lim.proposals
      · by_cases hk : k = ans.length
        · subst hk; rw [architect_at, architect_at]
          exact .inl (Steps.one (.refusedAgain rev r hl))
        · exact .inr ⟨architect_same hk⟩
      · by_cases hk : k = ans.length
        · subst hk; rw [architect_at, architect_answered]
          exact .inl (Steps.one (.refusedLast rev r (by omega)))
        · exact .inr ⟨architect_append hk (by cases prior <;> rfl)⟩
    · by_cases hk : k = ans.length
      · subst hk; rw [architect_at, architect_answered]
        exact .inl (Steps.one (.accept rev))
      · exact .inr ⟨architect_append hk rfl⟩
  | @same what prior s m hd rev =>
    simp only [Status.next, answer?, Phase.next, Spent.add, Spent.spend, Commit.refusal]
    by_cases hk : k = ans.length
    · subst hk; rw [architect_at, architect_answered]; exact .inl (Steps.one .same)
    · exact .inr ⟨architect_append hk rfl⟩
  | @drop ph s m hd rev why hdrop =>
    cases ph <;> simp [Phase.awaitsPlanner] at hdrop <;> exact .inr ⟨rfl⟩
  | _ =>
    refine .inr ⟨architect_holds ?_ ?_⟩
    all_goals (try simp only [Phase.next, Spent.add, Spent.spend, Commit.refusal, land,
      Spent.land, strike, Work.stop])
    all_goals (repeat' split) <;> rfl

-- One role acts at a time ----------------------------------------------------

/-- Whether role `r` acts at status `st`: its view is one where it acts. -/
def Status.acts (g : Planner.Goal) (st : Status) : Role → Prop
  | .worker => ∃ w, st.phase.worker st.spent = some w ∧ w.acting Worker.Live.acts = true
  | .foreman => ∃ f, st.phase.foreman st.spent = some f ∧ f.acting Foreman.Live.acts = true
  | .planner => (st.planner g).acting Planner.Live.acts = true
  | .architect => ∃ k a, st.architect k = some a ∧ a.acting (fun _ => true) = true

/-- A role acts only on its turn. -/
theorem Status.acts_turn {g : Planner.Goal} {st : Status} {r : Role} (h : st.acts g r) :
    st.phase.turn = some r := by
  obtain ⟨ph, ans, m, hd, s⟩ := st
  cases r with
  | worker =>
    obtain ⟨w, hw, ha⟩ := h
    cases ph <;> simp only [Phase.worker, Phase.turn] at hw ⊢ <;> (repeat' split at hw) <;>
      (try cases hw) <;> (try simp_all [At.acting]) <;> simp_all [Worker.Live.acts]
  | foreman =>
    obtain ⟨f, hf, ha⟩ := h
    cases ph <;> simp only [Phase.foreman, Phase.turn] at hf ⊢ <;> (repeat' split at hf) <;>
      (try cases hf) <;> simp_all [At.acting, Foreman.Live.acts]
  | planner =>
    cases ph <;> simp_all [Status.acts, Status.planner, Phase.turn, At.acting, Planner.Live.acts]
  | architect =>
    obtain ⟨k, a, hk, ha⟩ := h
    simp only [Status.architect] at hk
    split at hk
    · cases hk; rename_i x _
      cases x with
      | done _ r => cases r <;> simp [Planner.Consult.final, At.acting] at ha
      | limited _ _ => simp [Planner.Consult.final, At.acting] at ha
    · split at hk
      · cases ph <;> simp_all [Phase.asked, Phase.turn]
      · simp at hk

/-- At every status, at most one role acts: the one whose turn it is. Each
legal push comes from it (`Allowed.turn`), so a push wakes at most one
role: the next turn's. -/
theorem Status.one_acts {g : Planner.Goal} {st : Status} {r r' : Role} (h : st.acts g r)
    (h' : st.acts g r') : r = r' := by
  have := (Status.acts_turn h).symm.trans (Status.acts_turn h')
  simpa using this

-- The projections ------------------------------------------------------------

/-- The worker's view of a log. -/
abbrev workerView (l : Log) : Option Worker.State :=
  (status lim o l).phase.worker (status lim o l).spent
abbrev foremanView (l : Log) : Option Foreman.State :=
  (status lim o l).phase.foreman (status lim o l).spent
abbrev plannerView (g : Planner.Goal) (l : Log) : Planner.State := (status lim o l).planner g
abbrev architectView (k : Nat) (l : Log) : Option Architect.State :=
  (status lim o l).architect k

/-- No question has an architect before the log starts. -/
theorem architect_empty (k : Nat) : architectView lim o k [] = none := by
  simp only [architectView, status, Status.architect, List.getElem?_nil]
  by_cases k = 0 <;> simp [*, Phase.asked]

/-- Every legal log is a run of the worker's machine, from no worker. -/
def Goal.worker {l : Log} (h : Goal lim o l) :
    Run (Worker.machine.Peer) none (workerView lim o l) :=
  Hub.project (workerView lim o) _ (fun h lg => workerPart lim o lg (Hub.ok lim o h)) h

def Goal.foreman {l : Log} (h : Goal lim o l) :
    Run (Foreman.machine.Peer) none (foremanView lim o l) :=
  Hub.project (foremanView lim o) _ (fun _ lg => foremanPart lim o lg) h

/-- Every legal log is a run of the planner's machine, from its start. -/
def Goal.planner (g : Planner.Goal) {l : Log} (h : Goal lim o l) :
    Run (Planner.machine.Present) (Planner.State.awaiting g) (plannerView lim o g l) :=
  Hub.project (plannerView lim o g) _ (fun _ lg => plannerPart lim o g lg) h

/-- Every legal log is a run of each question's architect, from absent. -/
def Goal.architect (k : Nat) {l : Log} (h : Goal lim o l) :
    Run ((Architect.machine lim.proposals).Peer)
      (architectView lim o k []) (architectView lim o k l) :=
  Hub.project (architectView lim o k) _
    (fun {l} {_c} _h lg => architectPart lim o k (status lim o l).answers lg) h

end HubLog
