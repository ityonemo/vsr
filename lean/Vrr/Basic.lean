module

/-
Generic helpers for the model: function update, the cardinality of a list
taken as a set, counting and quorum intersection, and list prefixes.
-/

@[expose] public section

set_option linter.unusedSectionVars false

namespace Vrr

/-- `f` with `a` mapped to `b`. -/
def update {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) : α → β :=
  fun x => if x = a then b else f x

/-- The cardinality of a set given as a list that may repeat. -/
def card {α : Type} [DecidableEq α] (xs : List α) : Nat := xs.eraseDups.length

section

variable {α β : Type} [DecidableEq α]

theorem nodup_eraseDups : ∀ l : List α, l.eraseDups.Nodup
  | [] => List.nodup_nil
  | a :: as => by
    rw [List.eraseDups_cons]
    refine List.nodup_cons.mpr ⟨?_, nodup_eraseDups _⟩
    intro hmem
    have := (List.mem_filter.mp (List.mem_eraseDups.mp hmem)).2
    simp at this
termination_by l => l.length
decreasing_by
  have := List.length_filter_le (fun b => !b == a) as
  simp only [List.length_cons]
  omega

/-- A duplicate-free list inside another duplicate-free list is no longer. -/
theorem length_le_of_nodup_subset {l m : List α} (hl : l.Nodup) (hm : m.Nodup)
    (h : ∀ x ∈ l, x ∈ m) : l.length ≤ m.length := by
  induction l generalizing m with
  | nil => exact Nat.zero_le _
  | cons a t ih =>
    obtain ⟨hat, ht⟩ := List.nodup_cons.mp hl
    have ham : a ∈ m := h a (List.mem_cons_self ..)
    have hsub : ∀ x ∈ t, x ∈ m.erase a := by
      intro x hx
      have hne : x ≠ a := fun hxa => hat (hxa ▸ hx)
      exact (List.mem_erase_of_ne hne).mpr (h x (List.mem_cons_of_mem _ hx))
    have := ih ht (hm.erase a) hsub
    rw [List.length_erase_of_mem ham] at this
    have : 0 < m.length := List.length_pos_of_mem ham
    simp only [List.length_cons]
    omega

theorem card_mono {l m : List α} (h : ∀ x ∈ l, x ∈ m) : card l ≤ card m := by
  unfold card
  apply length_le_of_nodup_subset (nodup_eraseDups l) (nodup_eraseDups m)
  intro x hx
  exact List.mem_eraseDups.mpr (h x (List.mem_eraseDups.mp hx))

theorem card_append_le (l new : List α) : card l ≤ card (l ++ new) :=
  card_mono (fun _ hx => List.mem_append_left _ hx)

theorem nodup_map_of_inj {f : α → β} {l : List α} (hl : l.Nodup)
    (hf : ∀ a ∈ l, ∀ b ∈ l, f a = f b → a = b) : (l.map f).Nodup := by
  induction l with
  | nil => exact List.nodup_nil
  | cons a t ih =>
    obtain ⟨hat, ht⟩ := List.nodup_cons.mp hl
    refine List.nodup_cons.mpr ⟨?_, ih ht ?_⟩
    · intro hmem
      obtain ⟨b, hb, hfb⟩ := List.mem_map.mp hmem
      have := hf a (List.mem_cons_self ..) b (List.mem_cons_of_mem _ hb) hfb.symm
      exact hat (this ▸ hb)
    · intro x hx y hy hxy
      exact hf x (List.mem_cons_of_mem _ hx) y (List.mem_cons_of_mem _ hy) hxy

/--
The values `f` takes on a list, where `f` tells its elements apart, form a
duplicate-free list as long as the list's cardinality.
-/
theorem exists_nodup_image {f : α → Nat} {l : List α}
    (hf : ∀ a ∈ l, ∀ b ∈ l, f a = f b → a = b) :
    ∃ img : List Nat, img.Nodup ∧ img.length = card l ∧
      (∀ x ∈ img, ∃ a ∈ l, f a = x) := by
  refine ⟨l.eraseDups.map f, ?_, by simp [card], ?_⟩
  · apply nodup_map_of_inj (nodup_eraseDups l)
    intro a ha b hb
    exact hf a (List.mem_eraseDups.mp ha) b (List.mem_eraseDups.mp hb)
  · intro x hx
    obtain ⟨a, ha, rfl⟩ := List.mem_map.mp hx
    exact ⟨a, List.mem_eraseDups.mp ha, rfl⟩

/-- Two duplicate-free lists of numbers below `n`, longer than `n` together, share an element. -/
theorem pigeonhole {n : Nat} {l₁ l₂ : List Nat} (h₁ : l₁.Nodup) (h₂ : l₂.Nodup)
    (hb₁ : ∀ x ∈ l₁, x < n) (hb₂ : ∀ x ∈ l₂, x < n) (hlen : n < l₁.length + l₂.length) :
    ∃ x, x ∈ l₁ ∧ x ∈ l₂ := by
  apply Classical.byContradiction
  intro hdis
  have hdisj : ∀ a ∈ l₁, ∀ b ∈ l₂, a ≠ b := by
    intro a ha b hb hab
    exact hdis ⟨a, ha, hab ▸ hb⟩
  have hnd : (l₁ ++ l₂).Nodup := List.nodup_append.mpr ⟨h₁, h₂, hdisj⟩
  have := length_le_of_nodup_subset hnd List.nodup_range (m := List.range n) (by
    intro x hx
    rcases List.mem_append.mp hx with h | h
    · exact List.mem_range.mpr (hb₁ x h)
    · exact List.mem_range.mpr (hb₂ x h))
  simp only [List.length_append, List.length_range] at this
  omega

end

/-! ## Prefixes -/

theorem take_eq_of_prefix {α : Type} {A B : List α} (h : A <+: B) {k : Nat}
    (hk : k ≤ A.length) : B.take k = A.take k := by
  obtain ⟨t, rfl⟩ := h
  exact List.take_append_of_le_length hk

theorem take_length_of_prefix {α : Type} {A B : List α} (h : A <+: B) :
    B.take A.length = A := by
  obtain ⟨t, rfl⟩ := h
  simp

theorem getElem?_of_prefix {α : Type} {A B : List α} (h : A <+: B) {i : Nat}
    (hi : i < A.length) : B[i]? = A[i]? := by
  obtain ⟨t, rfl⟩ := h
  exact List.getElem?_append_left hi

/-- Two prefixes of one list: one is a prefix of the other. -/
theorem prefix_comparable {α : Type} {A B C : List α} (ha : A <+: C) (hb : B <+: C) :
    A <+: B ∨ B <+: A := by
  rcases Nat.le_total A.length B.length with h | h
  · exact Or.inl (List.prefix_of_prefix_length_le ha hb h)
  · exact Or.inr (List.prefix_of_prefix_length_le hb ha h)

theorem prefix_self {α : Type} (l : List α) : l <+: l := ⟨[], List.append_nil _⟩

theorem prefix_concat_of_getElem? {α : Type} {A B : List α} {x : α} (h : A <+: B)
    (hx : B[A.length]? = some x) : A ++ [x] <+: B := by
  obtain ⟨t, rfl⟩ := h
  cases t with
  | nil => simp at hx
  | cons y t =>
    simp at hx
    subst hx
    exact ⟨t, by simp⟩

end Vrr
