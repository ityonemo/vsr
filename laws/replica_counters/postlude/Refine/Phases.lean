module

public import Refine.DidReq

@[expose] public section

/-! The phases of a view change and of a request, carried out by the code:
the counterparts of the model's `timeouts`, `follow_all`, `dvc_all`,
`start_all` and `synced_extend` (lean/Vrr/Liveness.lean). Each phase is a run
of steps of the replicas `G` alone, on clean events, after which the cluster
and the model's state are in a given relation. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- A run of steps of the replicas `G` alone, on clean events, each step's
effects all carried out. -/
inductive GRun (depth : Nat) (ids : Vrr.Replica c → Term) (G : List (Vrr.Replica c)) :
    Cluster c → Cluster c → Prop where
  | refl {cs : Cluster c} : GRun depth ids G cs cs
  | step {cs cs' : Cluster c} {p : Vrr.Replica c} {e r' : Term} {E : List Term} : p ∈ G → Clean e →
      Delivered ids p cs.net e →
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) →
      GRun depth ids G (afterStep cs p r' E) cs' → GRun depth ids G cs cs'

namespace GRun

variable {depth : Nat} {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)}

theorem trans {cs cs' cs'' : Cluster c} (first : GRun depth ids G cs cs') (second : GRun depth ids G cs' cs'') :
    GRun depth ids G cs cs'' := by
  induction first with
  | refl => exact second
  | step hp clean delivered stepped _ ih => exact .step hp clean delivered stepped (ih second)

theorem single {cs : Cluster c} {p : Vrr.Replica c} {e r' : Term} {E : List Term} (hp : p ∈ G) (clean : Clean e)
    (delivered : Delivered ids p cs.net e)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E])) :
    GRun depth ids G cs (afterStep cs p r' E) :=
  .step hp clean delivered stepped .refl

/-- A run of `G` is a run of the cluster on clean events. -/
theorem reach {cs cs' : Cluster c} (run : GRun depth ids G cs cs') (start : CleanReach depth ids cs) :
    CleanReach depth ids cs' := by
  induction run with
  | refl => exact start
  | step _ clean delivered stepped _ ih => exact ih (.step start (.step clean delivered stepped))

/-- The network only grows. -/
theorem net {cs cs' : Cluster c} (run : GRun depth ids G cs cs') : ∀ x ∈ cs.net, x ∈ cs'.net := by
  induction run with
  | refl => exact fun _ h => h
  | step _ _ _ _ _ ih => exact fun x h => ih x (List.mem_append_left _ h)

/-- A replica outside `G` keeps its state. -/
theorem outside {cs cs' : Cluster c} (run : GRun depth ids G cs cs') {q : Vrr.Replica c} (hq : q ∉ G) :
    cs'.reps q = cs.reps q := by
  induction run with
  | refl => rfl
  | step hp _ _ _ _ ih =>
    rw [ih]
    have : q ≠ _ := fun h => hq (h ▸ hp)
    simp [Vrr.update, this]

end GRun

/-- The cluster `cs`, related to `s`, can reach by a run of `G` a cluster and
a model state in the relation `Q`. -/
def Reached (depth : Nat) (ids : Vrr.Replica c → Term) (G : List (Vrr.Replica c)) (cs : Cluster c)
    (Q : Cluster c → Vrr.Sys c Term → Prop) : Prop :=
  ∃ cs' s', GRun depth ids G cs cs' ∧ LiveRel depth ids cs' s' ∧ Q cs' s'

theorem Reached.bind {depth : Nat} {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {Q R : Cluster c → Vrr.Sys c Term → Prop} (first : Reached depth ids G cs Q)
    (next : ∀ cs' s', LiveRel depth ids cs' s' → Q cs' s' → Reached depth ids G cs' R) :
    Reached depth ids G cs R := by
  obtain ⟨cs₁, s₁, run₁, live₁, q₁⟩ := first
  obtain ⟨cs₂, s₂, run₂, live₂, r₂⟩ := next cs₁ s₁ live₁ q₁
  exact ⟨cs₂, s₂, run₁.trans run₂, live₂, r₂⟩

theorem Reached.mono' {depth : Nat} {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {Q R : Cluster c → Vrr.Sys c Term → Prop} (reached : Reached depth ids G cs Q)
    (weaker : ∀ cs' s', LiveRel depth ids cs' s' → Q cs' s' → R cs' s') : Reached depth ids G cs R := by
  obtain ⟨cs', s', run, live, q⟩ := reached
  exact ⟨cs', s', run, live, weaker cs' s' live q⟩

theorem Reached.mono {depth : Nat} {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {Q R : Cluster c → Vrr.Sys c Term → Prop} (reached : Reached depth ids G cs Q)
    (weaker : ∀ cs' s', Q cs' s' → R cs' s') : Reached depth ids G cs R := by
  obtain ⟨cs', s', run, live, q⟩ := reached
  exact ⟨cs', s', run, live, weaker cs' s' q⟩

theorem clean_timeout : Clean (.atom "primary_inactivity_timeout") :=
  ⟨fun _ _ _ event => by have := event.struct; simp [Bound, Term.getMapKeys] at this,
    fun h => by simp [Bound, Term.getMapKeys] at h⟩

theorem clean_heartbeat : Clean (.atom "heartbeat_tick") :=
  ⟨fun _ _ _ event => by have := event.struct; simp [Bound, Term.getMapKeys] at this,
    fun h => by simp [Bound, Term.getMapKeys] at h⟩

/-! ### Phase A: the driver times out to view `V` (§6.1) -/

/-- A replica `d` of `G` that is not a normal primary times out `j + 1`
times: it is in view change in the view `j + 1` past its own, having sent no
DO-VIEW-CHANGE and counted no START-VIEW-CHANGE, and its START-VIEW-CHANGE
for that view is on the network for every other replica; no other replica
changes. -/
theorem timeouts_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {d : Vrr.Replica c} (live : LiveRel depth ids cs s) (hd : d ∈ G)
    (np : ¬ ((s.procs d).status = .normal ∧ d = Vrr.primary c (s.procs d).viewNum)) (one : 1 ≤ c.f) (j : Nat) :
    Reached depth ids G cs fun cs' s' => (s'.procs d).viewNum = (s.procs d).viewNum + j + 1 ∧
      (s'.procs d).status = .viewChange ∧ (s'.procs d).dvcSent = false ∧
      Bound "start_view_changes" (cs'.reps d) (Term.list []) ∧
      (∀ q, q ≠ d → s'.procs q = s.procs q) ∧ (∀ q, q ≠ d → cs'.reps q = cs.reps q) ∧
      ∀ q, q ≠ d → OnNet ids cs'.net q (.startViewChange ((s.procs d).viewNum + j + 1) d.val) := by
  induction j with
  | zero =>
    obtain ⟨r', E, stepped, s', live', view, vc, dvc, svcs, others, on⟩ := take_timeout depth live np one
    refine ⟨_, s', .single hd clean_timeout .timeout stepped, live', view, vc, dvc, ?_, others,
      fun q hq => by simp [Vrr.update, hq], on⟩
    simpa [Vrr.update] using svcs
  | succ j ih =>
    refine ih.bind fun cs₁ s₁ live₁ ⟨view₁, vc₁, _, _, others₁, reps₁, _⟩ => ?_
    have np₁ : ¬ ((s₁.procs d).status = .normal ∧ d = Vrr.primary c (s₁.procs d).viewNum) := by
      rw [vc₁]; simp
    obtain ⟨r', E, stepped, s', live', view, vc, dvc, svcs, others, on⟩ := take_timeout depth live₁ np₁ one
    refine ⟨_, s', .single hd clean_timeout .timeout stepped, live', by rw [view, view₁]; omega, vc, dvc, ?_,
      fun q hq => by rw [others q hq, others₁ q hq], fun q hq => by simp [Vrr.update, hq, reps₁ q hq],
      fun q hq => by rw [view₁] at on; simpa [Nat.add_assoc] using on q hq⟩
    simpa [Vrr.update] using svcs


/-- A run of `G` over the list `l`: each element, in order, takes the cluster
from a relation on what came before to one on what came before and it. -/
theorem Reached.each {depth : Nat} {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {α : Type}
    (l : List α) (Inv : List α → Cluster c → Vrr.Sys c Term → Prop) {cs : Cluster c} {s : Vrr.Sys c Term}
    (live : LiveRel depth ids cs s) (start : Inv [] cs s)
    (next : ∀ pre x post, l = pre ++ x :: post → ∀ cs s, LiveRel depth ids cs s → Inv pre cs s →
      Reached depth ids G cs (Inv (pre ++ [x]))) :
    Reached depth ids G cs (Inv l) := by
  suffices h : ∀ post pre, l = pre ++ post → Reached depth ids G cs (Inv pre) → Reached depth ids G cs (Inv l) from
    h l [] rfl ⟨cs, s, .refl, live, start⟩
  intro post
  induction post with
  | nil => intro pre h r; simpa [h] using r
  | cons x post ih =>
    intro pre h r
    exact ih (pre ++ [x]) (by simp [h]) (r.bind fun cs' s' live' inv' => next pre x post h cs' s' live' inv')

/-! ### Phases B and C: `G` joins view `V` and sends DO-VIEW-CHANGE (§6.1, §6.2) -/

/-- The replica `q` is in view change in `V`; if it has sent DO-VIEW-CHANGE,
it is on the network; it has counted the START-VIEW-CHANGEs of `heard`, and has
sent DO-VIEW-CHANGE once it has counted `f`. -/
def AtV (ids : Vrr.Replica c → Term) (cs : Cluster c) (s : Vrr.Sys c Term) (V : Nat) (q : Vrr.Replica c)
    (heard : List (Vrr.Replica c)) : Prop :=
  (s.procs q).viewNum = V ∧ (s.procs q).status = .viewChange ∧
    ((s.procs q).dvcSent = true → DvcOnNet ids cs.net q V) ∧
    ∃ Q : List (Vrr.Replica c), Bound "start_view_changes" (cs.reps q) (Term.list (Q.map ids)) ∧
      (∀ y ∈ heard, y ∈ Q) ∧ (c.f ≤ Q.length → (s.procs q).dvcSent = true)

/-- START-VIEW-CHANGE of `V` from `q` is on the network for every other
replica. -/
def SentSvc (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (V : Nat) (q : Vrr.Replica c) : Prop :=
  ∀ x, x ≠ q → OnNet ids net x (.startViewChange V q.val)

theorem SentSvc.mono {ids : Vrr.Replica c → Term} {net net' : List (Term × Term)} {V : Nat} {q : Vrr.Replica c}
    (sent : SentSvc ids net V q) (grow : ∀ x ∈ net, x ∈ net') : SentSvc ids net' V q :=
  fun x hx => (sent x hx).mono grow

/-- What a replica holds of view `V` survives steps of others. -/
theorem AtV.frame {ids : Vrr.Replica c → Term} {cs cs' : Cluster c} {s s' : Vrr.Sys c Term} {V : Nat}
    {q : Vrr.Replica c} {heard : List (Vrr.Replica c)} (at_ : AtV ids cs s V q heard)
    (proc : s'.procs q = s.procs q) (rep : cs'.reps q = cs.reps q) (grow : ∀ x ∈ cs.net, x ∈ cs'.net) :
    AtV ids cs' s' V q heard := by
  obtain ⟨view, vc, sent, Q, svcs, has, due⟩ := at_
  rw [← proc] at view vc sent due
  exact ⟨view, vc, fun h => (sent h).mono grow, Q, rep ▸ svcs, has, due⟩

theorem AtV.less {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term} {V : Nat}
    {q : Vrr.Replica c} {heard heard' : List (Vrr.Replica c)} (at_ : AtV ids cs s V q heard)
    (sub : ∀ y ∈ heard', y ∈ heard) : AtV ids cs s V q heard' := by
  obtain ⟨view, vc, sent, Q, svcs, has, due⟩ := at_
  exact ⟨view, vc, sent, Q, svcs, fun y hy => has y (sub y hy), due⟩

/-- Lists of replicas with the same names are the same. -/
theorem map_ids_inj {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) : ∀ {Q Q' : List (Vrr.Replica c)}, Q.map ids = Q'.map ids → Q = Q'
  | [], [], _ => rfl
  | [], _ :: _, h => by simp at h
  | _ :: _, [], h => by simp at h
  | a :: Q, b :: Q', h => by
    simp only [List.map_cons, List.cons.injEq] at h
    rw [ids_inj named h.1, map_ids_inj named h.2]

/-- The replica `q`, after taking the START-VIEW-CHANGE of `y`, is in view
`V`, in view change. -/
theorem atV_of_did {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {q y : Vrr.Replica c} {V : Nat} {b : Prop} {heard : List (Vrr.Replica c)}
    (live : LiveRel depth ids cs s) (did : SvcDid ids q y V (cs.reps q))
    (dvc : DvcOk ids cs.net q V b (cs.reps q)) (before : b → DvcOnNet ids cs.net q V)
    (has : ∀ Q : List (Vrr.Replica c), Bound "start_view_changes" (cs.reps q) (Term.list (Q.map ids)) →
      ∀ x ∈ heard, x ∈ Q) :
    AtV ids cs s V q heard := by
  have holds := live.rel.holds q
  obtain ⟨view, status, -⟩ := did
  obtain ⟨b', hb', sent, Q, svcs, due⟩ := dvc
  have hd := holds_dvc holds hb'
  refine ⟨holds_view holds view, holds_status holds status, fun h => ?_, Q, svcs, has Q svcs,
    fun h => hd ▸ due h⟩
  rw [hd] at h
  exact (sent h).elim before id

/-- Phase B: each replica of `l`, in a lower view, takes the
START-VIEW-CHANGE of `d` for `V`, joining `V`. -/
theorem follow_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {d : Vrr.Replica c} {V : Nat} (live : LiveRel depth ids cs s) (one : 1 ≤ c.f)
    (l : List (Vrr.Replica c)) (inG : ∀ q ∈ l, q ∈ G) (nodup : l.Nodup) (notd : d ∉ l)
    (lower : ∀ q ∈ l, (s.procs q).viewNum < V) (driver : AtV ids cs s V d []) (sentd : SentSvc ids cs.net V d) :
    Reached depth ids G cs fun cs' s' => (∀ q ∈ l, AtV ids cs' s' V q [] ∧ SentSvc ids cs'.net V q) ∧
      AtV ids cs' s' V d [] ∧ SentSvc ids cs'.net V d ∧
      (∀ q, q ∉ l → q ≠ d → s'.procs q = s.procs q ∧ cs'.reps q = cs.reps q) ∧ (∀ x ∈ cs.net, x ∈ cs'.net) := by
  refine Reached.each (G := G) l (fun pre cs' s' => (∀ q ∈ pre, AtV ids cs' s' V q [] ∧ SentSvc ids cs'.net V q) ∧
      AtV ids cs' s' V d [] ∧ SentSvc ids cs'.net V d ∧
      (∀ q, q ∉ pre → q ≠ d → s'.procs q = s.procs q ∧ cs'.reps q = cs.reps q) ∧
      (∀ x ∈ cs.net, x ∈ cs'.net)) live
    ⟨by simp, driver, sentd, fun _ _ _ => ⟨rfl, rfl⟩, fun _ h => h⟩ ?_
  intro pre x post hl cs₁ s₁ live₁ ⟨done, atd, sentd₁, rest, grow₁⟩
  have hx : x ∈ l := by rw [hl]; simp
  have xd : x ≠ d := fun h => notd (h ▸ hx)
  have xpre : x ∉ pre := by
    rw [hl] at nodup
    exact fun h => (List.nodup_append.mp nodup).2.2 x h x List.mem_cons_self rfl
  obtain ⟨same, -⟩ := rest x xpre xd
  obtain ⟨e, r', E, clean, delivered, stepped, s', live', others, did, dvc, sent⟩ :=
    take_svc_later depth live₁ (sentd₁ x xd) (by rw [same]; exact lower x hx) one
  have grow : ∀ y ∈ cs₁.net, y ∈ (afterStep cs₁ x r' E).net := fun y h => List.mem_append_left _ h
  refine ⟨_, s', .single (inG x hx) clean delivered stepped,
    live', ⟨fun q hq => ?_, atd.frame (others d (Ne.symm xd)) (by simp [Vrr.update, Ne.symm xd]) grow,
      sentd₁.mono grow, fun q hq hqd => ?_, fun y h => grow y (grow₁ y h)⟩⟩
  · rcases List.mem_append.mp hq with hq | hq
    · have hqx : q ≠ x := fun h => xpre (h ▸ hq)
      obtain ⟨atq, sentq⟩ := done q hq
      exact ⟨atq.frame (others q hqx) (by simp [Vrr.update, hqx]) grow, sentq.mono grow⟩
    · rw [List.mem_singleton.mp hq]
      exact ⟨atV_of_did (heard := []) live' (by simpa [Vrr.update] using did) (by simpa [Vrr.update] using dvc)
        (fun (h : False) => h.elim) (by simp), sent⟩
  · have hqx : q ≠ x := fun h => hq (by simp [h])
    obtain ⟨p1, p2⟩ := rest q (fun h => hq (List.mem_append_left _ h)) hqd
    exact ⟨by rw [others q hqx, p1], by simp [Vrr.update, hqx, p2]⟩


/-- A list holding the distinct members of `l` is at least as long. -/
theorem length_le_of_sub {α : Type} [DecidableEq α] :
    ∀ {l Q : List α}, l.Nodup → (∀ x ∈ l, x ∈ Q) → l.length ≤ Q.length
  | [], _, _, _ => Nat.zero_le _
  | a :: l, Q, nodup, sub => by
    obtain ⟨notin, nodup'⟩ := List.nodup_cons.mp nodup
    have ha : a ∈ Q := sub a List.mem_cons_self
    have := length_le_of_sub (Q := Q.erase a) nodup' fun x hx =>
      (List.mem_erase_of_ne fun (h : x = a) => notin (h ▸ hx)).mpr (sub x (List.mem_cons_of_mem _ hx))
    rw [List.length_erase_of_mem ha] at this
    have : 0 < Q.length := List.length_pos_of_mem ha
    simp only [List.length_cons]; omega

/-- Phase C, one receiver: the replica `x`, in view change in `V`, takes the
START-VIEW-CHANGE of each sender of `l`, counting them all. -/
theorem svcs_to_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {V : Nat} {x : Vrr.Replica c} {heard : List (Vrr.Replica c)}
    (live : LiveRel depth ids cs s) (hx : x ∈ G) (at_ : AtV ids cs s V x heard) (l : List (Vrr.Replica c))
    (senders : ∀ y ∈ l, y ≠ x ∧ SentSvc ids cs.net V y) :
    Reached depth ids G cs fun cs' s' => AtV ids cs' s' V x (heard ++ l) ∧
      (∀ q, q ≠ x → s'.procs q = s.procs q ∧ cs'.reps q = cs.reps q) ∧ (∀ m ∈ cs.net, m ∈ cs'.net) := by
  refine Reached.each (G := G) l (fun pre cs' s' => AtV ids cs' s' V x (heard ++ pre) ∧
      (∀ q, q ≠ x → s'.procs q = s.procs q ∧ cs'.reps q = cs.reps q) ∧ (∀ m ∈ cs.net, m ∈ cs'.net)) live
    ⟨by simpa using at_, fun _ _ => ⟨rfl, rfl⟩, fun _ h => h⟩ ?_
  intro pre y post hl cs₁ s₁ live₁ ⟨at₁, rest, grow₁⟩
  obtain ⟨yx, sent⟩ := senders y (by rw [hl]; simp)
  obtain ⟨view₁, vc₁, dvc₁, Q₁, svcs₁, has₁, -⟩ := at₁
  have on := (sent.mono grow₁) x (Ne.symm yx)
  rw [← view₁] at on
  obtain ⟨e, r', E, clean, delivered, stepped, s', live', others, did, dvc, counts⟩ :=
    take_svc_current depth live₁ on vc₁
  have grow : ∀ m ∈ cs₁.net, m ∈ (afterStep cs₁ x r' E).net := fun m h => List.mem_append_left _ h
  obtain ⟨Q', svcs', sub, hy⟩ := counts Q₁ svcs₁
  refine ⟨_, s', .single hx clean delivered stepped, live', ?_, fun q hq => ?_, fun m h => grow m (grow₁ m h)⟩
  · rw [view₁] at did dvc
    refine atV_of_did live' (by simpa [Vrr.update] using did) (by simpa [Vrr.update] using dvc)
      (fun h => (dvc₁ h).mono grow) fun Q hQ x' hx' => ?_
    have : Q = Q' := map_ids_inj (live₁.rel.holds x).named
      (list_inj (bound_unique (by simpa [Vrr.update] using hQ) svcs'))
    subst this
    rcases List.mem_append.mp hx' with h | h
    · exact sub x' (has₁ x' (by simp [h]))
    · rcases List.mem_append.mp h with h | h
      · exact sub x' (has₁ x' (by simp [h]))
      · rw [List.mem_singleton.mp h]; exact hy yx
  · obtain ⟨p1, p2⟩ := rest q hq
    exact ⟨by rw [others q hq, p1], by simp [Vrr.update, hq, p2]⟩

/-- Phase C: every replica of `G`, in view change in `V`, takes the
START-VIEW-CHANGE of every other; each has then counted `f` of them and sent
DO-VIEW-CHANGE (§6.1 step 2), on the network for the primary of `V`. -/
theorem svc_all_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {V : Nat} (live : LiveRel depth ids cs s) (nodup : G.Nodup)
    (size : G.length = c.f + 1) (ready : ∀ q ∈ G, AtV ids cs s V q [] ∧ SentSvc ids cs.net V q) :
    Reached depth ids G cs fun cs' s' => ∀ q ∈ G, (s'.procs q).viewNum = V ∧
      (s'.procs q).status = .viewChange ∧ DvcOnNet ids cs'.net q V := by
  refine (Reached.each (G := G) G (fun pre cs' s' => (∀ q ∈ G, AtV ids cs' s' V q [] ∧ SentSvc ids cs'.net V q) ∧
      ∀ q ∈ pre, AtV ids cs' s' V q (G.erase q)) live ⟨ready, by simp⟩ ?_).mono ?_
  · intro pre x post hl cs₁ s₁ live₁ ⟨all₁, done₁⟩
    have hx : x ∈ G := by rw [hl]; simp
    have xpre : x ∉ pre := by
      rw [hl] at nodup
      exact fun h => (List.nodup_append.mp nodup).2.2 x h x List.mem_cons_self rfl
    refine (svcs_to_run depth live₁ hx (all₁ x hx).1 (G.erase x) fun y hy => ?_).mono
      fun cs' s' ⟨atx, rest, grow⟩ => ⟨fun q hq => ?_, fun q hq => ?_⟩
    · have := (List.Nodup.mem_erase_iff nodup).mp hy
      exact ⟨this.1, (all₁ y this.2).2⟩
    · by_cases qx : q = x
      · subst qx; exact ⟨atx.less (by simp), (all₁ q hq).2.mono grow⟩
      · obtain ⟨p1, p2⟩ := rest q qx
        exact ⟨(all₁ q hq).1.frame p1 p2 grow, (all₁ q hq).2.mono grow⟩
    · rcases List.mem_append.mp hq with hq | hq
      · have qx : q ≠ x := fun h => xpre (h ▸ hq)
        obtain ⟨p1, p2⟩ := rest q qx
        exact (done₁ q hq).frame p1 p2 grow
      · rw [List.mem_singleton.mp hq]; simpa using atx
  · intro cs' s' ⟨_, done⟩ q hq
    obtain ⟨view, vc, sent, Q, -, has, due⟩ := done q hq
    have len : c.f ≤ Q.length := by
      have := length_le_of_sub (nodup.erase q) has
      rw [List.length_erase_of_mem hq, size] at this; omega
    exact ⟨view, vc, sent (due len)⟩


/-! ### Phase D: the primary of `V` starts it (§6.3) -/

/-- A list each member of which is related to a member of `M`, no two to the
same one, is no longer than `M`. -/
theorem length_le_of_rel {α β : Type} [DecidableEq β] (R : α → β → Prop) :
    ∀ {Q : List α} {M : List β}, Q.Nodup → (∀ q ∈ Q, ∃ e ∈ M, R q e) →
      (∀ q q' e, R q e → R q' e → q = q') → Q.length ≤ M.length
  | [], _, _, _, _ => Nat.zero_le _
  | q :: Q, M, nodup, each, uniq => by
    obtain ⟨notin, nodup'⟩ := List.nodup_cons.mp nodup
    obtain ⟨e, he, hq⟩ := each q List.mem_cons_self
    have := length_le_of_rel R (M := M.erase e) nodup' (fun q' hq' => by
      obtain ⟨e', he', hq''⟩ := each q' (List.mem_cons_of_mem _ hq')
      refine ⟨e', (List.mem_erase_of_ne fun (h : e' = e) => notin ?_).mpr he', hq''⟩
      rw [uniq q' q e (h ▸ hq'') hq] at hq'; exact hq') uniq
    rw [List.length_erase_of_mem he] at this
    have : 0 < M.length := List.length_pos_of_mem he
    simp only [List.length_cons]; omega

/-- A map holding the names of the distinct replicas of `G` has at least as
many entries. -/
theorem keys_count {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) {G : List (Vrr.Replica c)} (nodup : G.Nodup) {D : List (Term × Term)}
    (has : ∀ q ∈ G, (Term.mapLookup D (ids q)).isSome) : G.length ≤ (Term.mapEntries D).length := by
  classical
  refine length_le_of_rel (fun q (e : Term × Term) => Term.compareExact (Term.fuel (ids q) e.1) (ids q) e.1 = .eq)
    nodup (fun q hq => ?_) fun q q' e h h' => ids_of_exact named
      (Term.compareExact_eq_trans h (Term.compareExact_eq_symm h'))
  obtain ⟨v, found⟩ := Option.isSome_iff_exists.mp (has q hq)
  rw [← Term.mapLookup_mapEntries] at found
  obtain ⟨e, he, same, -⟩ := lookup_mem found
  exact ⟨e, he, same⟩

/-- Phase D: the primary `P` of `V`, in view change in `V`, takes the
DO-VIEW-CHANGEs of `G`, its own among them, and so starts `V` (§6.3). -/
theorem dvc_collect_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)}
    {cs : Cluster c} {s : Vrr.Sys c Term} {V : Nat} {P : Vrr.Replica c} (live : LiveRel depth ids cs s)
    (nodup : G.Nodup) (size : G.length = c.f + 1) (hP : P ∈ G) (pr : P = Vrr.primary c V)
    (view : (s.procs P).viewNum = V) (vc : (s.procs P).status = .viewChange)
    (dvcs : ∀ q ∈ G, DvcOnNet ids cs.net q V) :
    Reached depth ids G cs fun cs' s' => StartedOn ids cs'.net P V (cs'.reps P) ∧
      (∀ q, q ≠ P → s'.procs q = s.procs q ∧ cs'.reps q = cs.reps q) := by
  refine (Reached.each (G := G) G (fun pre cs' s' => (StartedOn ids cs'.net P V (cs'.reps P) ∨
      ((s'.procs P).viewNum = V ∧ (s'.procs P).status = .viewChange ∧ (pre = [] ∨
        ∃ D, Bound "do_view_changes" (cs'.reps P) (.map D) ∧ (∀ q ∈ pre, (Term.mapLookup D (ids q)).isSome) ∧
          ¬ (c.f < (Term.mapEntries D).length ∧ (Term.mapLookup D (ids P)).isSome = true)))) ∧
      (∀ q, q ≠ P → s'.procs q = s.procs q ∧ cs'.reps q = cs.reps q) ∧ (∀ m ∈ cs.net, m ∈ cs'.net))
      live ⟨.inr ⟨view, vc, .inl rfl⟩, fun _ _ => ⟨rfl, rfl⟩, fun _ h => h⟩ ?_).mono ?_
  · intro pre x post hl cs₁ s₁ live₁ ⟨state₁, rest, grow₁⟩
    rcases state₁ with started | ⟨view₁, vc₁, prior⟩
    · exact ⟨cs₁, s₁, .refl, live₁, .inl started, rest, grow₁⟩
    have hx : x ∈ G := by rw [hl]; simp
    obtain ⟨cmds, lnv, k, on⟩ := dvcs x hx
    rw [← pr] at on
    obtain ⟨e, r', E, clean, delivered, stepped, s', live', others, did⟩ :=
      take_dvc depth live₁ (on.mono grow₁) view₁ vc₁ pr
    have grow : ∀ m ∈ cs₁.net, m ∈ (afterStep cs₁ P r' E).net := fun m h => List.mem_append_left _ h
    refine ⟨_, s', .single hP clean delivered stepped, live', ?_, fun q hq => ?_, fun m h => grow m (grow₁ m h)⟩
    · rcases did with started | ⟨view', vc', D', dvcs', sub, has, idle⟩
      · exact .inl (by simpa [Vrr.update] using started)
      · refine .inr ⟨view', vc', .inr ⟨D', by simpa [Vrr.update] using dvcs', fun q hq => ?_, idle⟩⟩
        rcases List.mem_append.mp hq with hq | hq
        · rcases prior with rfl | ⟨D, dvcsD, hasD, -⟩
          · simp at hq
          · exact sub D dvcsD _ (hasD q hq)
        · rw [List.mem_singleton.mp hq]; exact has
    · obtain ⟨p1, p2⟩ := rest q hq
      exact ⟨by rw [others q hq, p1], by simp [Vrr.update, hq, p2]⟩
  · intro cs' s' ⟨state, rest, _⟩
    refine ⟨?_, rest⟩
    rcases state with started | ⟨-, -, prior⟩
    · exact started
    rcases prior with h | ⟨D, -, has, idle⟩
    · rw [h] at hP; simp at hP
    exfalso
    refine idle ⟨?_, has P hP⟩
    have := keys_count (live.rel.holds P).named nodup has
    omega


/-! ### Phase E: the backups of `G` install `V` (§6.4) -/

/-- The replicas of `G` are normal in view `V`, its primary among them, all
with logs of length `n`. -/
def InstalledAt (G : List (Vrr.Replica c)) (s : Vrr.Sys c Term) (V n : Nat) : Prop :=
  Vrr.primary c V ∈ G ∧ ∀ q ∈ G, (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧
    (s.procs q).log.length = n

/-- Phase E: the backups of `G`, in view change in `V`, take the primary's
START-VIEW and are normal in `V` with its log. -/
theorem install_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {V : Nat} {P : Vrr.Replica c} (live : LiveRel depth ids cs s) (nodup : G.Nodup)
    (hP : P ∈ G) (pr : P = Vrr.primary c V) (started : StartedOn ids cs.net P V (cs.reps P))
    (rest : ∀ q ∈ G, q ≠ P → (s.procs q).viewNum = V ∧ (s.procs q).status = .viewChange) :
    Reached depth ids G cs fun _ s' => ∃ n, InstalledAt G s' V n := by
  obtain ⟨view, status, cmds, K, op, on⟩ := started
  have holds := live.rel.holds P
  refine (Reached.each (G := G) (G.erase P) (fun pre cs' s' =>
      (∀ q ∈ pre, (s'.procs q).viewNum = V ∧ (s'.procs q).status = .normal ∧ (s'.procs q).log.length = cmds.length) ∧
      (∀ q, q ∉ pre → s'.procs q = s.procs q) ∧ (∀ m ∈ cs.net, m ∈ cs'.net))
      live ⟨by simp, fun _ _ => rfl, fun _ h => h⟩ ?_).mono ?_
  · intro pre x post hl cs₁ s₁ live₁ ⟨done, same, grow₁⟩
    have hx : x ∈ G.erase P := by rw [hl]; simp
    obtain ⟨xP, xG⟩ := (List.Nodup.mem_erase_iff nodup).mp hx
    have xpre : x ∉ pre := by
      have nd := nodup.erase P
      rw [hl] at nd
      exact fun h => (List.nodup_append.mp nd).2.2 x h x List.mem_cons_self rfl
    obtain ⟨vx, cx⟩ := rest x xG xP
    obtain ⟨e, r', E, clean, delivered, stepped, s', live', others, vw, st, opn, -⟩ :=
      take_start_view depth live₁ ((on x xP).mono grow₁) (by rw [← pr]; exact Ne.symm xP)
        (.inr ⟨by rw [same x xpre]; exact vx, by rw [same x xpre]; exact cx⟩)
    have holds' : Holds (disp (depth + 2)) ids x r' s' := by
      simpa [afterStep, Vrr.update] using live'.rel.holds x
    refine ⟨_, s', .single xG clean delivered stepped, live', ⟨fun q hq => ?_, fun q hq => ?_,
      fun m h => List.mem_append_left _ (grow₁ m h)⟩⟩
    · rcases List.mem_append.mp hq with hq | hq
      · have qx : q ≠ x := fun h => xpre (h ▸ hq)
        rw [others q qx]; exact done q hq
      · rw [List.mem_singleton.mp hq]
        exact ⟨holds_view holds' vw, holds_status holds' st, holds_op holds' opn⟩
    · have qx : q ≠ x := fun h => hq (by simp [h])
      rw [others q qx]; exact same q fun h => hq (List.mem_append_left _ h)
  · intro cs' s' ⟨done, same, _⟩
    refine ⟨cmds.length, pr ▸ hP, fun q hq => ?_⟩
    by_cases qP : q = P
    · subst qP
      have notin : q ∉ G.erase q := fun h => ((List.Nodup.mem_erase_iff nodup).mp h).1 rfl
      rw [same q notin]
      exact ⟨holds_view holds view, holds_status holds status, holds_op holds op⟩
    · exact done q ((List.Nodup.mem_erase_iff nodup).mpr ⟨qP, hq⟩)

/-! ### The driver (§5.1, §7) -/

/-- Some replica of `G` comes to be other than a normal primary: if each is
one, the one in the lower view takes the heartbeat COMMIT of the one in the
higher and enters view change. -/
theorem driver_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} (live : LiveRel depth ids cs s) (nodup : G.Nodup) (size : G.length = c.f + 1)
    (one : 1 ≤ c.f) :
    Reached depth ids G cs fun _ s' => ∃ d ∈ G,
      ¬ ((s'.procs d).status = .normal ∧ d = Vrr.primary c (s'.procs d).viewNum) := by
  by_cases h : ∃ d ∈ G, ¬ ((s.procs d).status = .normal ∧ d = Vrr.primary c (s.procs d).viewNum)
  · exact ⟨cs, s, .refl, live, h⟩
  have all : ∀ d ∈ G, (s.procs d).status = .normal ∧ d = Vrr.primary c (s.procs d).viewNum :=
    fun d hd => Classical.byContradiction fun hn => h ⟨d, hd, hn⟩
  have lower : ∀ x y, x ∈ G → y ∈ G → (s.procs x).viewNum < (s.procs y).viewNum →
      Reached depth ids G cs fun _ s' => ∃ d ∈ G,
        ¬ ((s'.procs d).status = .normal ∧ d = Vrr.primary c (s'.procs d).viewNum) := by
    intro x y hx hy lt
    have xy : x ≠ y := fun e => by subst e; omega
    obtain ⟨r', E, stepped, s₁, live₁, others₁, on⟩ := take_heartbeat depth live (all y hy)
    obtain ⟨e, r'', E', clean, delivered, stepped', s₂, live₂, -, -, vc⟩ :=
      take_commit_later depth live₁ (on x xy) (by rw [others₁ x xy]; exact (all x hx).1)
        (by rw [others₁ x xy]; exact lt)
    refine ⟨_, s₂, .step hy clean_heartbeat .heartbeat stepped (.single hx clean delivered stepped'), live₂,
      x, hx, fun h => ?_⟩
    rw [vc] at h; cases h.1
  match G, nodup, size with
  | [], _, size => simp at size
  | [_], _, size => simp at size; omega
  | a :: b :: G', nodup, _ =>
    have ab : a ≠ b := fun e => by subst e; exact (List.nodup_cons.mp nodup).1 List.mem_cons_self
    have ha : a ∈ a :: b :: G' := List.mem_cons_self
    have hb : b ∈ a :: b :: G' := List.mem_cons_of_mem _ List.mem_cons_self
    have ne : (s.procs a).viewNum ≠ (s.procs b).viewNum := fun e => by
      have pa := (all a ha).2
      have pb := (all b hb).2
      rw [e] at pa
      exact ab (pa.trans pb.symm)
    rcases Nat.lt_or_gt_of_ne ne with lt | lt
    · exact lower a b ha hb lt
    · exact lower b a hb ha lt

/-- **Reaching a view, the code's part** (§6): from any state of the cluster
whose events are clean, any `f + 1` replicas can on their own, with the
others silent, without restarts, reach a view whose primary is one of them,
in which all of them are normal with logs of the same length. The
counterpart of the model's `reach_synced`. -/
theorem reach_installed (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} (live : LiveRel depth ids cs s) (nodup : G.Nodup) (size : G.length = c.f + 1)
    (one : 1 ≤ c.f) :
    Reached depth ids G cs fun _ s' => ∃ V n, InstalledAt G s' V n := by
  refine (driver_run depth live nodup size one).bind fun cs₁ s₁ live₁ ⟨d, hd, np⟩ => ?_
  let M := (G.map fun q => (s₁.procs q).viewNum).foldl max 0
  have hM : ∀ q ∈ G, (s₁.procs q).viewNum ≤ M :=
    fun q hq => Vrr.le_foldl_max (List.mem_map_of_mem (f := fun q => (s₁.procs q).viewNum) hq) 0
  let V := c.n * (M + 1) + d.val
  have pV : Vrr.primary c V = d := by
    apply Fin.ext
    show (c.n * (M + 1) + d.val) % c.n = d.val
    rw [Nat.mul_add_mod, Nat.mod_eq_of_lt d.isLt]
  have MV : M < V := by
    have := Nat.le_mul_of_pos_left (M + 1) c.n_pos
    show M < c.n * (M + 1) + d.val
    omega
  have dM := hM d hd
  have hVd : (s₁.procs d).viewNum + (V - (s₁.procs d).viewNum - 1) + 1 = V := by omega
  refine (timeouts_run depth live₁ hd np one (V - (s₁.procs d).viewNum - 1)).bind
    fun cs₂ s₂ live₂ ⟨view₂, vc₂, dvc₂, svcs₂, others₂, _, on₂⟩ => ?_
  rw [hVd] at view₂ on₂
  have atd : AtV ids cs₂ s₂ V d [] := by
    refine ⟨view₂, vc₂, fun h => ?_, [], by simpa using svcs₂, by simp, fun h => ?_⟩
    · rw [dvc₂] at h; cases h
    · simp at h; omega
  have notd : d ∉ G.erase d := fun h => ((List.Nodup.mem_erase_iff nodup).mp h).1 rfl
  refine (follow_run depth live₂ one (G.erase d) (fun q hq => ((List.Nodup.mem_erase_iff nodup).mp hq).2)
    (nodup.erase d) notd (fun q hq => by
      obtain ⟨qd, qG⟩ := (List.Nodup.mem_erase_iff nodup).mp hq
      rw [others₂ q qd]; exact Nat.lt_of_le_of_lt (hM q qG) MV) atd on₂).bind
    fun cs₃ s₃ live₃ ⟨followed, atd₃, sentd₃, _, _⟩ => ?_
  refine (svc_all_run (V := V) depth live₃ nodup size fun q hq => ?_).bind fun cs₄ s₄ live₄ all₄ => ?_
  · by_cases qd : q = d
    · subst qd; exact ⟨atd₃, sentd₃⟩
    · exact followed q ((List.Nodup.mem_erase_iff nodup).mpr ⟨qd, hq⟩)
  obtain ⟨vd₄, cd₄, -⟩ := all₄ d hd
  refine (dvc_collect_run depth live₄ nodup size hd pV.symm vd₄ cd₄ fun q hq => (all₄ q hq).2.2).bind
    fun cs₅ s₅ live₅ ⟨started₅, rest₅⟩ => ?_
  refine (install_run depth live₅ nodup hd pV.symm started₅ fun q hq qd => ?_).mono
    fun _ _ ⟨n, inst⟩ => ⟨V, n, inst⟩
  rw [(rest₅ q qd).1]
  exact ⟨(all₄ q hq).1, (all₄ q hq).2.1⟩


/-! ### Committing a request (§5.2–§5.4) -/

/-- The backups of `G` take the primary's PREPARE of op `n + 1`: each is then
normal in `V` with a log of length `n + 1`, its PREPARE-OK on the network for
the primary. -/
theorem prepare_all_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {V n k : Nat} {cmd : Term} (live : LiveRel depth ids cs s) (nodup : G.Nodup)
    (ready : ∀ x ∈ G.erase (Vrr.primary c V), (s.procs x).viewNum = V ∧ (s.procs x).status = .normal ∧
      (s.procs x).log.length = n ∧ OnNet ids cs.net x (.prepare V cmd (n + 1) k)) :
    Reached depth ids G cs fun cs' s' =>
      (∀ x ∈ G.erase (Vrr.primary c V), (s'.procs x).viewNum = V ∧ (s'.procs x).status = .normal ∧
        (s'.procs x).log.length = n + 1 ∧ OnNet ids cs'.net (Vrr.primary c V) (.prepareOk V (n + 1) x.val)) ∧
      (∀ x, x ∉ G.erase (Vrr.primary c V) → s'.procs x = s.procs x) ∧ (∀ m ∈ cs.net, m ∈ cs'.net) := by
  refine Reached.each (G := G) (G.erase (Vrr.primary c V)) (fun pre cs' s' =>
      (∀ x ∈ pre, (s'.procs x).viewNum = V ∧ (s'.procs x).status = .normal ∧
        (s'.procs x).log.length = n + 1 ∧ OnNet ids cs'.net (Vrr.primary c V) (.prepareOk V (n + 1) x.val)) ∧
      (∀ x, x ∉ pre → s'.procs x = s.procs x) ∧ (∀ m ∈ cs.net, m ∈ cs'.net))
      live ⟨by simp, fun _ _ => rfl, fun _ h => h⟩ ?_
  intro pre x post hl cs₁ s₁ live₁ ⟨done, same, grow₁⟩
  have hx : x ∈ G.erase (Vrr.primary c V) := by rw [hl]; simp
  obtain ⟨xP, xG⟩ := (List.Nodup.mem_erase_iff nodup).mp hx
  have xpre : x ∉ pre := by
    have nd := nodup.erase (Vrr.primary c V)
    rw [hl] at nd
    exact fun h => (List.nodup_append.mp nd).2.2 x h x List.mem_cons_self rfl
  obtain ⟨vx, nx, lx, on⟩ := ready x hx
  rw [← same x xpre] at vx nx lx
  obtain ⟨e, r', E, clean, delivered, stepped, s', live', others, len', view', normal', ok⟩ :=
    take_prepare depth live₁ (on.mono grow₁) nx vx xP (by omega)
  have grow : ∀ m ∈ cs₁.net, m ∈ (afterStep cs₁ x r' E).net := fun m h => List.mem_append_left _ h
  refine ⟨_, s', .single xG clean delivered stepped, live', ⟨fun q hq => ?_, fun q hq => ?_,
    fun m h => grow m (grow₁ m h)⟩⟩
  · rcases List.mem_append.mp hq with hq | hq
    · have qx : q ≠ x := fun h => xpre (h ▸ hq)
      obtain ⟨a, b, c', d'⟩ := done q hq
      exact ⟨by rw [others q qx]; exact a, by rw [others q qx]; exact b, by rw [others q qx]; exact c',
        d'.mono grow⟩
    · rw [List.mem_singleton.mp hq]
      exact ⟨view', normal', by omega, ok⟩
  · have qx : q ≠ x := fun h => hq (by simp [h])
    rw [others q qx]; exact same q fun h => hq (List.mem_append_left _ h)

/-- The primary `P` of `V`, normal with a log of length `n + 1`, takes the
PREPARE-OKs of `G`'s backups for op `n + 1`, and so commits it. -/
theorem prepare_ok_all_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} {V n : Nat} {P : Vrr.Replica c} (live : LiveRel depth ids cs s) (nodup : G.Nodup)
    (size : G.length = c.f + 1) (one : 1 ≤ c.f) (hP : P ∈ G) (pr : P = Vrr.primary c V)
    (view : (s.procs P).viewNum = V) (normal : (s.procs P).status = .normal)
    (len : (s.procs P).log.length = n + 1)
    (oks : ∀ x ∈ G.erase P, OnNet ids cs.net P (.prepareOk V (n + 1) x.val)) :
    Reached depth ids G cs fun cs' s' => (s'.procs P).viewNum = V ∧
      (s'.procs P).status = .normal ∧ (s'.procs P).log.length = n + 1 ∧ n + 1 ≤ (s'.procs P).commitNum ∧
      (∀ x, x ≠ P → s'.procs x = s.procs x) ∧ (∀ m ∈ cs.net, m ∈ cs'.net) := by
  refine (Reached.each (G := G) (G.erase P) (fun pre cs' s' =>
      ((s'.procs P).viewNum = V ∧ (s'.procs P).status = .normal ∧ (s'.procs P).log.length = n + 1) ∧
      (∀ x, x ≠ P → s'.procs x = s.procs x) ∧ (∀ m ∈ cs.net, m ∈ cs'.net) ∧
      (pre = [] ∨ ∃ O, Bound "prepare_oks" (cs'.reps P) (.map O) ∧
        (∀ y ∈ pre, ∃ b : Int, ((n + 1 : Nat) : Int) ≤ b ∧ Term.mapLookup O (ids y) = some (.integer b)) ∧
        ∀ m, Acked ids O m → m ≤ n + 1 → ∃ K : Nat, m ≤ K ∧ Bound "commit_number" (cs'.reps P) (.integer K)))
      live ⟨⟨view, normal, len⟩, fun _ _ => rfl, fun _ h => h, .inl rfl⟩ ?_).mono' ?_
  · intro pre x post hl cs₁ s₁ live₁ ⟨⟨view₁, normal₁, len₁⟩, same, grow₁, prior⟩
    have hx : x ∈ G.erase P := by rw [hl]; simp
    obtain ⟨xP, xG⟩ := (List.Nodup.mem_erase_iff nodup).mp hx
    obtain ⟨e, r', E, clean, delivered, stepped, s', live', others, view', normal', len', O', oks', mono', has', done'⟩ :=
      take_prepare_ok depth live₁ ((oks x hx).mono grow₁) normal₁ view₁ pr xP
    have grow : ∀ m ∈ cs₁.net, m ∈ (afterStep cs₁ P r' E).net := fun m h => List.mem_append_left _ h
    refine ⟨_, s', .single hP clean delivered stepped, live', ⟨view', normal', by omega⟩,
      fun q hq => by rw [others q hq]; exact same q hq, fun m h => grow m (grow₁ m h),
      .inr ⟨O', by simpa [Vrr.update] using oks', fun y hy => ?_, fun m ack hm => ?_⟩⟩
    · rcases List.mem_append.mp hy with hy | hy
      · rcases prior with rfl | ⟨O, oksO, hasO, -⟩
        · simp at hy
        · obtain ⟨a, ha, found⟩ := hasO y hy
          obtain ⟨b, hb, found'⟩ := mono' O oksO y a found
          exact ⟨b, by omega, found'⟩
      · rw [List.mem_singleton.mp hy]
        obtain ⟨b, hb, found⟩ := has'
        exact ⟨b, by omega, found⟩
    · obtain ⟨K, hK, commit⟩ := done' m ack (by omega)
      exact ⟨K, hK, by simpa [Vrr.update] using commit⟩
  · intro cs' s' live' ⟨⟨view', normal', len'⟩, same, grow, prior⟩
    have ne : G.erase P ≠ [] := by
      intro h
      have := List.length_erase_of_mem hP
      rw [h, size] at this; simp at this; omega
    rcases prior with h | ⟨O, oksO, hasO, done⟩
    · exact absurd h ne
    have acked : Acked ids O (n + 1) := ⟨G.erase P, nodup.erase P, by rw [List.length_erase_of_mem hP, size]; omega,
      fun y hy => by
        obtain ⟨b, hb, found⟩ := hasO y hy
        exact ⟨b.toNat, by omega, by rw [Int.toNat_of_nonneg (by omega)]; exact found⟩⟩
    obtain ⟨K, hK, commit⟩ := done (n + 1) acked (Nat.le_refl _)
    exact ⟨view', normal', len', by rw [holds_commit (live'.rel.holds P) commit]; exact hK, same, grow⟩


/-- **Committing a request, the code's part** (§5.2–§5.4): from a view `V`
installed at `G`, a REQUEST, of a client the primary has no record of, of an
operation `Vsr.LawKv` executes, is committed by `G` alone: the primary's
committed commands hold it, and `G` is still installed in `V`, with one more
op. The counterpart of the model's `synced_extend`. -/
theorem commit_request_run (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)}
    {cs : Cluster c} {s : Vrr.Sys c Term} {V n : Nat} (live : LiveRel depth ids cs s) (nodup : G.Nodup)
    (size : G.length = c.f + 1) (one : 1 ≤ c.f) (inst : InstalledAt G s V n) {e client op q : Term}
    (event : RequestEvent e client op q) (goodOp : GoodOp op)
    (fresh : ∀ T, Bound "client_table" (cs.reps (Vrr.primary c V)) (.map T) → Term.mapLookup T client = none) :
    Reached depth ids G cs fun _ s' => InstalledAt G s' V (n + 1) ∧
      .tuple #[client, q, op] ∈ Vrr.committed (s'.procs (Vrr.primary c V)) := by
  obtain ⟨hP, all⟩ := inst
  obtain ⟨vP, nP, lP⟩ := all _ hP
  obtain ⟨r', E, stepped, s₁, live₁, others₁, len₁, view₁, normal₁, on₁⟩ :=
    take_request depth live event goodOp ⟨nP, by rw [vP]⟩ fresh
  rw [vP, lP] at on₁
  rw [lP] at len₁
  rw [vP] at view₁
  have notP : Vrr.primary c V ∉ G.erase (Vrr.primary c V) :=
    fun h => ((List.Nodup.mem_erase_iff nodup).mp h).1 rfl
  refine Reached.bind (Q := fun cs' s' => cs' = afterStep cs (Vrr.primary c V) r' E ∧ s' = s₁)
    ⟨_, s₁, .single hP (clean_request event goodOp) (.request event) stepped, live₁, rfl, rfl⟩ ?_
  rintro _ _ _ ⟨rfl, rfl⟩
  refine (prepare_all_run (V := V) (n := n) (cmd := .tuple #[client, q, op])
    (k := (s.procs (Vrr.primary c V)).commitNum) depth live₁ nodup fun x hx => ?_).bind
    fun cs₂ s₂ live₂ ⟨prepared, same₂, grow₂⟩ => ?_
  · obtain ⟨xP, xG⟩ := (List.Nodup.mem_erase_iff nodup).mp hx
    obtain ⟨vx, nx, lx⟩ := all x xG
    exact ⟨by rw [others₁ x xP]; exact vx, by rw [others₁ x xP]; exact nx, by rw [others₁ x xP]; exact lx, on₁ x xP⟩
  refine (prepare_ok_all_run depth live₂ nodup size one hP rfl (by rw [same₂ _ notP]; exact view₁)
    (by rw [same₂ _ notP]; exact normal₁) (by rw [same₂ _ notP]; exact len₁)
    fun x hx => (prepared x hx).2.2.2).mono' fun cs₃ s₃ live₃ ⟨view₃, normal₃, len₃, commit₃, same₃, grow₃⟩ => ?_
  refine ⟨⟨hP, fun x hx => ?_⟩, ?_⟩
  · by_cases xP : x = Vrr.primary c V
    · subst xP; exact ⟨view₃, normal₃, len₃⟩
    · rw [same₃ x xP]
      exact ((prepared x ((List.Nodup.mem_erase_iff nodup).mpr ⟨xP, hx⟩)).imp id fun h => ⟨h.1, h.2.1⟩)
  · obtain ⟨x, hx⟩ : ∃ x, x ∈ G.erase (Vrr.primary c V) := by
      cases h : G.erase (Vrr.primary c V) with
      | nil =>
        have := List.length_erase_of_mem hP
        rw [h, size] at this; simp at this; omega
      | cons x _ => exact ⟨x, List.mem_cons_self⟩
    have xP := ((List.Nodup.mem_erase_iff nodup).mp hx).1
    obtain ⟨-, -, -, sent⟩ := ((on₁ x xP).mono fun m h => grow₃ m (grow₂ m h)).prepare live₃.rel
    obtain ⟨VL, inv⟩ := Vrr.reachable_inv live₃.rel.reach
    obtain ⟨-, -, -, get, -⟩ := inv.msg_inv _ sent
    have lnv : (s₃.procs (Vrr.primary c V)).lastNormalView = V := by
      exact ((inv.normal_iff _).mp normal₃).trans view₃
    have log := inv.leader_log (Vrr.primary c V) (by rw [lnv])
    rw [lnv] at log
    simp only [Nat.add_sub_cancel] at get
    rw [← log] at get
    exact List.mem_of_getElem? (i := n) (by
      rw [Vrr.committed, List.getElem?_take_of_lt (show n < (s₃.procs (Vrr.primary c V)).commitNum by omega)]
      exact get)

/-- **Liveness of the code** (§5, §6): from any state of the cluster whose
events are clean, any `f + 1` replicas can on their own, with the others
silent and without restarts, reach a view `V` installed at all of them,
from which each REQUEST of a client the primary has no record of, of an
operation `Vsr.LawKv` executes, they commit by themselves. The counterpart of
the model's `progress`, for `f ≥ 1`. -/
theorem progress_code (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    {s : Vrr.Sys c Term} (live : LiveRel depth ids cs s) (nodup : G.Nodup) (size : G.length = c.f + 1)
    (one : 1 ≤ c.f) :
    Reached depth ids G cs fun cs' s' => ∃ V n, InstalledAt G s' V n ∧
      ∀ e client op q, RequestEvent e client op q → GoodOp op →
        (∀ T, Bound "client_table" (cs'.reps (Vrr.primary c V)) (.map T) → Term.mapLookup T client = none) →
        Reached depth ids G cs' fun _ s'' => InstalledAt G s'' V (n + 1) ∧
          .tuple #[client, q, op] ∈ Vrr.committed (s''.procs (Vrr.primary c V)) :=
  (reach_installed depth live nodup size one).mono' fun cs' s' live' ⟨V, n, inst⟩ =>
    ⟨V, n, inst, fun _ _ _ _ event goodOp fresh =>
      commit_request_run depth live' nodup size one inst event goodOp fresh⟩


/-- `progress_code` for every run of the cluster whose events are clean. The
runs of `G` it gives are themselves such runs (`GRun.reach`). -/
theorem cluster_progress (depth : Nat) {ids : Vrr.Replica c → Term} {G : List (Vrr.Replica c)} {cs : Cluster c}
    (run : CleanReach depth ids cs) (nodup : G.Nodup) (size : G.length = c.f + 1) (one : 1 ≤ c.f) :
    Reached depth ids G cs fun cs' s' => ∃ V n, InstalledAt G s' V n ∧
      ∀ e client op q, RequestEvent e client op q → GoodOp op →
        (∀ T, Bound "client_table" (cs'.reps (Vrr.primary c V)) (.map T) → Term.mapLookup T client = none) →
        Reached depth ids G cs' fun _ s'' => InstalledAt G s'' V (n + 1) ∧
          .tuple #[client, q, op] ∈ Vrr.committed (s''.procs (Vrr.primary c V)) := by
  obtain ⟨s, live⟩ := clean_refines run
  exact progress_code depth live nodup size one

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
