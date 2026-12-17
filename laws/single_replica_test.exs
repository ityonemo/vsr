defmodule Vsr.Laws.SingleReplicaTest do
  @moduledoc """
  Laws for a group of one replica (`n = 1`, `f = 0`): the primary commits
  each request as soon as it receives it. These check that one replica does
  what SPECIFICATION.md says of normal operation (§5.2, §5.4) and of its own
  state (§3.1), with every interleaving of the clients' requests.
  """

  use ExUnit.Case, async: true
  use Lynx.Case

  require Vsr.Laws.Setup

  alias Vsr.Laws.Properties

  @moduletag timeout: :infinity

  @replica {Vsr.Laws.RefinedServer,
            {Vsr.LawKv,
             node_id: :r0,
             replicas: [:r0],
             cluster_size: 1,
             heartbeat_interval: :infinity,
             primary_inactivity_timeout: :infinity}}

  laws "single replica" do
    Vsr.Laws.Setup.declarations()

    def vsr([replica]), do: replica.state.vsr.replica

    server_law well_formed_and_linearizable,
      servers: [r0: @replica],
      clients: [clients: {Vsr.Laws.Client, :r0}],
      instances: 2,
      turns: 2,
      invariants: [r0: Properties.well_formed?(state.vsr.replica)],
      ensures:
        Properties.replies_match?(vsr(servers.r0), clients.clients) and
          Properties.at_most_once?(vsr(servers.r0)),
      # VsrServer enumerates maps, whose order only compiled code computes.
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """
  end
end
