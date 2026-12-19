defmodule Vsr.Laws.ReplicaCountersTest do
  @moduledoc """
  Laws over the pure replica core, `Vsr.Replica.step/2`, for every replica
  state and every event: no bound on the run, and Lean's kernel checks the
  proofs without trusting compiled code.

  The property is I1 and I2 of SPECIFICATION.md §3.1 in their simplest form:
  `op_number` is the length of the log, and `commit_number` is at most
  `op_number`. A step that raises is a crash of the replica, which the
  protocol survives, so the laws state what holds of every step that returns.
  """

  use ExUnit.Case, async: true
  use Lynx.Case

  require Vsr.Laws.Setup

  alias Vsr.Laws.ReplicaProperties
  alias Vsr.Message.GetRequestNumber

  @moduletag timeout: :infinity

  laws "replica counters" do
    Vsr.Laws.Setup.cutoffs()
    dynamic &Vsr.LawKv.handle_commit/2
    postlude ["replica_counters/postlude", "../lean"]

    law get_request_number_keeps_counters(replica, client_id),
      requires: ReplicaProperties.counters_consistent?(replica),
      ensures:
        ReplicaProperties.step_keeps_counters?(replica, %GetRequestNumber{client_id: client_id}),
      proof: ~LEAN"exact Grn.grn_law replica client_id requires"

    law step_keeps_counters(replica, event),
      requires: ReplicaProperties.well_formed?(replica, event),
      ensures: ReplicaProperties.step_keeps_counters?(replica, event),
      proof: ~LEAN"exact step_law replica event requires"

    law restore_exact(replica, entries, durable),
      requires: ReplicaProperties.restorable?(replica, entries, durable),
      ensures: ReplicaProperties.restore_exact?(replica, entries, durable),
      proof: ~LEAN"exact restore_law replica entries durable requires"

    law fresh_counters(node_id, replicas, cluster_size),
      requires: is_list(replicas),
      ensures: ReplicaProperties.fresh_consistent?(node_id, replicas, cluster_size),
      proof: ~LEAN"exact Refine.fresh_law node_id replicas cluster_size requires"
  end
end
