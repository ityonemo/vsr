defmodule Vsr.Laws.ThreeReplicasTest do
  @moduledoc """
  Laws for a group of three replicas (`n = 3`, `f = 1`) in normal operation:
  no failures, no timeouts, so the group stays in view 0 with primary `:r0`
  (SPECIFICATION.md §2). Every interleaving of the clients' requests and of
  the PREPARE, PREPARE-OK and COMMIT messages between replicas is explored.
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

  laws "three replicas" do
    Vsr.Laws.Setup.declarations()

    def vsr([replica]), do: replica.state.vsr.replica

    def replicas(servers), do: Enum.map([servers.r0, servers.r1, servers.r2], &%{state: vsr(&1)})

    server_law normal_operation,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [clients: {Vsr.Laws.Client, :r0}],
      instances: 1,
      turns: 2,
      invariants: [
        r0: Properties.well_formed?(state.vsr.replica),
        r1: Properties.well_formed?(state.vsr.replica),
        r2: Properties.well_formed?(state.vsr.replica)
      ],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match?(vsr(servers.r0), clients.clients) and
          Properties.at_most_once?(vsr(servers.r0)),
      # VsrServer enumerates maps, whose order only compiled code computes.
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """

    # Two clients with one request each, so their PREPAREs, PREPARE-OKs and
    # COMMITs interleave.
    server_law two_clients,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [clients: {Vsr.Laws.Client, :r0}],
      instances: 2,
      turns: 1,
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
