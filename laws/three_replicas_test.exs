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
    {VsrServer,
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

    def replicas(servers), do: [hd(servers.r0), hd(servers.r1), hd(servers.r2)]

    server_law normal_operation,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [clients: {Vsr.Laws.Client, :r0}],
      instances: 1,
      turns: 2,
      invariants: [
        r0: Properties.well_formed?(state),
        r1: Properties.well_formed?(state),
        r2: Properties.well_formed?(state)
      ],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match?(hd(servers.r0).state, clients.clients) and
          Properties.at_most_once?(hd(servers.r0).state),
      # VsrServer enumerates maps, whose order only compiled code computes.
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """
  end
end
