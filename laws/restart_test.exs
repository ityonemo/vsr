defmodule Vsr.Laws.RestartTest do
  @moduledoc """
  Laws for a group of three replicas (`n = 3`, `f = 1`) whose replicas crash
  and restart from disk (SPECIFICATION.md §8, correction). A nemesis client
  writes, fires backups' primary-inactivity timeouts and restarts any
  replica, at arbitrary points, so restarts are explored in the middle of
  normal operation and of view changes. Each restart must change nothing the
  model can see (`Vrr.restart`), and every other step must be a step of the
  model (`Vsr.Laws.RefinedServer`).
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

  laws "restart" do
    Vsr.Laws.Setup.declarations()

    def vsr([replica]), do: replica.state.vsr.replica

    def replicas(servers),
      do: Enum.map([servers.r0, servers.r1, servers.r2], &%{state: vsr(&1)})

    def safe?(replica),
      do:
        Properties.log_well_formed?(replica.vsr.replica) and
          Properties.executed_prefix?(replica.vsr.replica)

    server_law restart_safety,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [
        clients: {Vsr.Laws.NemesisClient, timeouts: [:r1, :r2], restarts: [:r0, :r1, :r2]}
      ],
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
