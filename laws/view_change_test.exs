defmodule Vsr.Laws.ViewChangeTest do
  @moduledoc """
  Laws for a group of three replicas (`n = 3`, `f = 1`) across view changes
  (SPECIFICATION.md §6). A nemesis client fires backups' primary-inactivity
  timeouts at arbitrary points, so every interleaving of client requests,
  normal-operation messages and view-change messages is explored.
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

  laws "view change" do
    Vsr.Laws.Setup.declarations()

    def replicas(servers), do: [hd(servers.r0), hd(servers.r1), hd(servers.r2)]

    def safe?(replica),
      do: Properties.log_well_formed?(replica) and Properties.executed_prefix?(replica)

    # I1–I5 at every step, and S1 (agreement) and S7 (linearizable replies)
    # at the end, with one write and one timeout, in either order.
    server_law view_change_safety,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [clients: {Vsr.Laws.NemesisClient, [:r1, :r2]}],
      instances: 1,
      turns: 2,
      invariants: [r0: safe?(state), r1: safe?(state), r2: safe?(state)],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match_longest?(replicas(servers), clients.clients),
      # VsrServer enumerates maps, whose order only compiled code computes.
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """
  end
end
