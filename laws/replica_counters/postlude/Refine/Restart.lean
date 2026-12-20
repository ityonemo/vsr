module

public import Refine.Fresh

@[expose] public section

/-! A replica restarts from its disk (§8): `VsrServer.init/1` restores a new
replica from the log and the durable state its disk holds. Restored from a
disk that held a replica, it holds of the model's state as that replica did,
so a crash and restart is no step of the model at all. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

open Elixir.Vsr.Laws.ReplicaCountersTest

variable {c : Vrr.Config}

theorem bound_unput {k s : String} {x y : Term} {E : List (Term × Term)}
    (holds : Bound k (.map (Term.mapPut (.atom s) y E)) x) (other : s ≠ k) : Bound k (.map E) x := by
  unfold Bound at *
  rw [Term.getMapKeys_mapPut] at holds
  simpa [Ne.symm other] using holds

/-- The keys restoring from a durable state sets, before the client table
and the state machine. -/
def restoreKeys : List String :=
  ["view_number", "status", "last_normal_view", "do_view_change_sent", "log", "op_number", "commit_number"]

/-- What `restore/3` leaves of `v₀` from the log `l` of the commands `cmds`
and the durable state `D` of commit-number `c`. -/
structure RestoredFull (v₀ : Term) (l cmds : List Term) (D : List (Term × Term)) (c : Nat) (v : Term) : Prop where
  base : Base v l l.length (.integer c)
  pins : ∀ k ∈ durableKeys, k ≠ "commit_number" → ∀ x, Bound k (.map D) x → Bound k v x
  keeps : Keeps ("client_table" :: "inner" :: restoreKeys) v₀ v
  table : ∃ T, Bound "client_table" v (.map T) ∧ TableOk T l
  exec : ExecOk v (cmds.take c)

open Elixir.Vsr.Replica in
theorem restore_full (depth : Nat) {E D : List (Term × Term)} {l cmds : List Term} {c : Nat}
    (pre : Pre (.map E)) (table₀ : Bound "client_table" (.map E) (.map []))
    (inner₀ : Bound "inner" (.map E) kv0) (logAbs : LogAbs 1 l cmds)
    (commit : Bound "commit_number" (.map D) (.integer c)) (within : c ≤ l.length)
    (has : ∀ k ∈ durableKeys, ∃ x, Bound k (.map D) x) :
    Returns (RestoredFull (.map E) l cmds D c) («restore/3» (disp (depth + 2)) (.map E) (Term.list l) (.map D)) := by
  have shape₀ : TableOk [] [] := by simp [TableOk, Term.mapLookup]
  obtain ⟨vn, hvn⟩ := has "view_number" (by decide)
  obtain ⟨st, hst⟩ := has "status" (by decide)
  obtain ⟨ln, hln⟩ := has "last_normal_view" (by decide)
  obtain ⟨dv, hdv⟩ := has "do_view_change_sent" (by decide)
  unfold «restore/3»
  simp only [hvn, hst, hln, hdv, commit, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»,
    Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := fun v => Base v l l.length (.integer 0) ∧
      (∀ k ∈ durableKeys, k ≠ "commit_number" → ∀ x, Bound k (.map D) x → Bound k v x) ∧
      Keeps restoreKeys (.map E) v) ?_
    fun v ⟨base, pins, keeps⟩ => ?_
  · obtain ⟨n, cluster, one⟩ := pre.cluster
    obtain ⟨S, votes⟩ := pre.votes
    obtain ⟨R, M, replicas, set⟩ := pre.replicas
    obtain ⟨D0, dvcs⟩ := pre.dvcs
    have struct := pre.struct
    have effects := pre.effects
    have module := pre.module
    iterate 6 refine update_then ?_
    refine update_returns ⟨⟨?_, ?_, ?_, ?_, ⟨[], ?_⟩, ?_, ⟨n, ?_, one⟩, ⟨S, ?_⟩, ⟨[], ?_⟩, ⟨R, M, ?_, set⟩,
      ⟨D0, ?_⟩⟩, ?_, ?_⟩
    all_goals try puts
    · intro k hk hne x hx
      simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
      rcases hk with rfl | rfl | rfl | rfl | rfl
      · obtain rfl : x = vn := (List.cons.inj (hx.symm.trans hvn)).1
        puts
      · obtain rfl : x = st := (List.cons.inj (hx.symm.trans hst)).1
        puts
      · obtain rfl : x = ln := (List.cons.inj (hx.symm.trans hln)).1
        puts
      · exact absurd rfl hne
      · obtain rfl : x = dv := (List.cons.inj (hx.symm.trans hdv)).1
        puts
    · intro k hk x hx
      simp only [restoreKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at hk
      obtain ⟨h₁, h₂, h₃, h₄, h₅, h₆, h₇⟩ := hk
      exact ((((((hx.put (Ne.symm h₁)).put (Ne.symm h₂)).put (Ne.symm h₃)).put (Ne.symm h₄)).put
        (Ne.symm h₅)).put (Ne.symm h₆)).put (Ne.symm h₇)
  have table₁ : Bound "client_table" v (.map []) := keeps _ (by decide) _ table₀
  refine Returns.bind ((rebuild_keeps (depth + 2) base (Int.le_refl 0)).and
      (rebuild_table (depth + 2) base table₁ shape₀ logAbs.keyed).returns) fun v₁ ⟨⟨base₁, keeps₁⟩, T₁, tb₁, ok₁, from₁⟩ => ?_
  -- Nothing is executed yet: the state machine is as it begins, and the table has no results.
  have exec₁ : ExecOk v₁ (cmds.take 0) :=
    ⟨T₁, kv0, tb₁, keeps₁ _ (by decide) _ (keeps _ (by decide) _ inner₀), by simpa using Exec.nil kv0,
      fun key q x h => by
        rcases from₁ _ h with ⟨e, he, -⟩ | ⟨q', h2⟩
        · simp at he
        · simp at h2⟩
  have base₁' : Base v₁ l l.length (.integer ((0 : Nat) : Int)) := base₁
  refine ((apply_committed_restore depth base₁ c (Int.natCast_nonneg c)).and
      (apply_committed_exec depth base₁' logAbs tb₁ ok₁ exec₁ c within _ (strict := False.elim)).returns).mono
      fun v₂ ⟨⟨base₂, keeps₂⟩, _, _, ⟨T₂, tb₂, ok₂⟩, exec₂⟩ =>
    ⟨base₂, fun k hk hne x hx => ?_, fun k hk x hx => ?_, ⟨T₂, tb₂, ok₂⟩, by simpa using exec₂⟩
  · simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
    refine keeps₂ k ?_ x (keeps₁ k ?_ x (pins k (by simp [durableKeys, hk]) hne x hx)) <;>
      rcases hk with rfl | rfl | rfl | rfl | rfl <;> simp_all
  · simp only [restoreKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at hk
    refine keeps₂ k ?_ x (keeps₁ k ?_ x (keeps k ?_ x hx)) <;> simp_all [restoreKeys]

/-- `p`'s state in the model is as a replica begins, if a replica that holds
of it is. -/
theorem initial_of {r : Term} {ps : Vrr.ProcState Term} (abs : Abs r ps) (init : Initial r)
    {L : List Term} (log : Bound "log" r (Term.list L)) (empty : L = []) : InitialProc ps := by
  obtain ⟨iv, is, il, ic, id⟩ := init
  obtain ⟨L', log', logAbs⟩ := abs.log
  obtain rfl : L' = L := list_eq (bound_same log' log)
  subst empty
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · simpa using bound_same abs.view iv
  · have := bound_same abs.status is
    cases h : ps.status <;> simp_all [statusTerm]
  · cases h : ps.log <;> simp_all [LogAbs]
  · simpa using bound_same abs.commit ic
  · simpa using bound_same abs.lnv il
  · have := bound_same abs.dvc id
    cases h : ps.dvcSent <;> simp_all [boolTerm]

/-- A replica as a server first starts it has an empty log and its durable
state as a replica begins: an empty disk holds it. -/
theorem fresh_disk (depth : Nat) {node reps size r₀ : Term}
    (fresh : Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size = .ok r₀) :
    Bound "log" r₀ (Term.list []) ∧ Initial r₀ := by
  obtain ⟨R, M, n, shape, rfl⟩ := fresh_shape depth fresh
  have key : ∀ (k : String) (x : Term), Bound k (.map freshFields) x → k ∉ "log" :: bootKeys →
      Bound k (.map (freshMap node R n)) x := fun _ _ h ne => freshMap_bound h ne
  refine ⟨by simp only [freshMap]; exact Bound.put_same, key _ _ rfl (by decide), ?_, key _ _ rfl (by decide),
    key _ _ rfl (by decide), key _ _ rfl (by decide)⟩
  simp only [freshMap, bootMap, newMap]
  exact (Bound.put_same.put (by decide)).put (by decide)

open Elixir.Vsr.Replica in
/-- A replica that restarts, as `VsrServer.init/1` restarts it from a disk
that held the replica `r`, holds of the model's state as `r` did, given the
configuration that first started it (§8). -/
theorem reboot_holds (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {node reps size r₀ r r' : Term} {k : Disk} (reach : Vrr.Reachable s)
    (fresh : Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size = .ok r₀)
    (named₀ : Named (disp (depth + 2)) ids p r₀)
    (holds : Holds (disp (depth + 2)) ids p r s) (disk : DiskOf r k)
    (rebooted : Elixir.Vsr.Laws.ReplicaProperties.«reboot/5» (disp (depth + 2)) node reps size
      (Term.list k.log) k.durable = .ok r') :
    Holds (disp (depth + 2)) ids p r' s ∧ DiskOf r' k := by
  obtain ⟨klog, kdur⟩ := disk
  have abs := holds.abs
  obtain ⟨L, logr, logAbs⟩ := abs.log
  have hL : k.log = L := list_eq (bound_same klog logr)
  rcases kdur with ⟨hnil, hlog, init⟩ | ⟨D, hD, binds⟩
  · have same : r' = r₀ := by
      unfold Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» at fresh
      rw [hnil, hlog, Term.list_nil] at rebooted
      rw [rebooted] at fresh
      cases fresh; rfl
    subst same
    obtain ⟨log₀, init₀⟩ := fresh_disk depth fresh
    exact ⟨fresh_holds depth (initial_of abs init klog hlog) fresh named₀,
      by rw [hlog]; exact log₀, Or.inl ⟨hnil, hlog, init₀⟩⟩
  obtain ⟨R, M, n, shape, eq⟩ := boot_shape depth rebooted
  have restored := rebooted
  rw [eq, hD] at restored
  unfold Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» at fresh
  rw [eq] at fresh
  unfold «restore/3» at fresh
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true] at fresh
  obtain rfl := update_ok fresh
  have key : ∀ (k : String) (x : Term), Bound k (.map freshFields) x → k ∉ bootKeys →
      Bound k (.map (bootMap node R n)) x := fun _ _ h ne => bootMap_bound h ne
  have size : Bound "cluster_size" (.map (bootMap node R n)) (.integer c.n) :=
    bound_unput named₀.size (by decide)
  have pre : Pre (.map (bootMap node R n)) := by
    refine ⟨key _ _ rfl (by decide), key _ _ rfl (by decide), key _ _ rfl (by decide),
      ⟨c.n, size, by have := c.n_pos; omega⟩, ⟨[], key _ _ rfl (by decide)⟩, ⟨[], key _ _ rfl (by decide)⟩,
      ⟨R, M, ?_, shape⟩, ⟨[], key _ _ rfl (by decide)⟩, fun k hk => ?_⟩
    · simp only [bootMap, newMap]; exact ((Bound.put_same.put (by decide)).put (by decide)).put (by decide)
    · simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
      rcases hk with rfl | rfl | rfl | rfl | rfl
      · exact ⟨_, key _ _ rfl (by decide)⟩
      · exact ⟨_, by simp only [bootMap, newMap]; exact Bound.put_same.put (by decide)⟩
      · exact ⟨_, key _ _ rfl (by decide)⟩
      · exact ⟨_, key _ _ rfl (by decide)⟩
      · exact ⟨_, key _ _ rfl (by decide)⟩
  have commitD : Bound "commit_number" (.map D) (.integer (s.procs p).commitNum) :=
    binds _ (by decide) _ abs.commit
  have hasD : ∀ k ∈ durableKeys, ∃ x, Bound k (.map D) x := fun k hk => by
    simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
    rcases hk with rfl | rfl | rfl | rfl | rfl
    · exact ⟨_, binds _ (by decide) _ abs.view⟩
    · exact ⟨_, binds _ (by decide) _ abs.status⟩
    · exact ⟨_, binds _ (by decide) _ abs.lnv⟩
    · exact ⟨_, commitD⟩
    · exact ⟨_, binds _ (by decide) _ abs.dvc⟩
  have C_le : (s.procs p).commitNum ≤ k.log.length := by
    obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
    rw [hL, logAbs.length]; exact inv.commit_le p
  have inner₀ : Bound "inner" (.map (bootMap node R n)) kv0 := by simp only [bootMap]; exact Bound.put_same
  have returns := restore_full depth pre (key _ _ rfl (by decide)) inner₀ (hL ▸ logAbs) commitD C_le hasD
  rw [restored, Returns_ok] at returns
  obtain ⟨base', pins, keeps, ⟨T, tb, ok⟩, exec⟩ := returns
  have pin : ∀ (k : String) (x : Term), k ∈ durableKeys → k ≠ "commit_number" → Bound k r x → Bound k r' x :=
    fun k x hk hne h => pins k hk hne x (binds k hk x h)
  have kept : ∀ (k : String) (x : Term), k ∉ "client_table" :: "inner" :: restoreKeys →
      Bound k (.map freshFields) x → k ∉ bootKeys → Bound k r' x := fun k x hk h ne => keeps k hk x (key k x h ne)
  have abs' : Abs r' (s.procs p) := by
    refine ⟨pin _ _ (by decide) (by decide) abs.view, pin _ _ (by decide) (by decide) abs.status, abs.live,
      ⟨L, hL ▸ base'.log, logAbs⟩, base'.commit, pin _ _ (by decide) (by decide) abs.lnv,
      pin _ _ (by decide) (by decide) abs.dvc, ?_, ⟨T, k.log, tb, base'.log, hL ▸ ok⟩, exec⟩
    have := base'.op
    rw [hL, logAbs.length] at this
    exact this
  refine ⟨⟨abs', Mem.empty s (kept _ _ (by decide) rfl (by decide)) (kept _ _ (by decide) rfl (by decide))
    (kept _ _ (by decide) rfl (by decide)), Named.of_fixed named₀ fun k hk x h => ?_,
    ⟨k.log, (s.procs p).commitNum, base'⟩, kept _ _ (by decide) rfl (by decide),
    kept _ _ (by decide) rfl (by decide)⟩,
    base'.log, Or.inr ⟨D, hD, fun k hk x h => ?_⟩⟩
  · simp only [fixedKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
    refine keeps k ?_ x (bound_unput h ?_) <;> rcases hk with rfl | rfl | rfl | rfl | rfl <;> decide
  · by_cases commit : k = "commit_number"
    · subst commit
      obtain rfl := bound_same h base'.commit
      exact commitD
    · obtain ⟨y, hy⟩ := hasD k hk
      obtain rfl := bound_same h (pins k hk commit y hy)
      exact hy

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
