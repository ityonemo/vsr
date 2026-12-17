defmodule Vsr.Laws.ClientRecoveryTest do
  @moduledoc """
  Laws for a client that crashes and recovers under the same client id
  (SPECIFICATION.md §8.1), with three replicas in normal operation. The
  client fetches its latest request number from any two replicas, which may
  lag behind the primary, and continues from the largest answer plus 2.
  """

  use ExUnit.Case, async: true
  use Lynx.Case

  require Vsr.Laws.Setup

  alias Vsr.Laws.Properties

  @moduletag timeout: :infinity

  replica = fn node_id ->
    {Vsr.Laws.RefinedServer,
     {Vsr.LawKv,
      node_id: node_id,
      replicas: [:r0, :r1, :r2],
      cluster_size: 3,
      heartbeat_interval: :infinity,
      primary_inactivity_timeout: :infinity}}
  end

  @r0 replica.(:r0)
  @r1 replica.(:r1)
  @r2 replica.(:r2)

  laws "client recovery" do
    Vsr.Laws.Setup.declarations()

    def vsr([replica]), do: replica.state.vsr.replica

    def replicas(servers), do: Enum.map([servers.r0, servers.r1, servers.r2], &%{state: vsr(&1)})

    # Two writes, a restart, and a write: the shortest run in which a stale
    # answer (0, from a replica that has not seen either write) would make the
    # client reuse request number 2.
    server_law recovery,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [clients: {Vsr.Laws.RecoveringClient, :r0}],
      instances: 1,
      turns: 4,
      invariants: [
        r0: Properties.well_formed?(state.vsr.replica),
        r1: Properties.well_formed?(state.vsr.replica),
        r2: Properties.well_formed?(state.vsr.replica)
      ],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match?(vsr(servers.r0), clients.clients) and
          Properties.at_most_once?(vsr(servers.r0)),
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """
  end
end
