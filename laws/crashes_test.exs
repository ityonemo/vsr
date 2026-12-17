defmodule Vsr.Laws.CrashesTest do
  @moduledoc """
  Laws for three replicas that crash and recover, or are partitioned and
  healed, several at once (SPECIFICATION.md §1, §8). A nemesis client injects
  these faults (`Vsr.Laws.RefinedServer`, "Network faults") at any point of
  the run, into any set of replicas at once, so up to all three are down
  together.

  The bounds on turns only limit how many runs are explored. The protocol
  assumes no bound on faults: its model (`lean/Vrr/Model.lean`) lets any
  message be lost, duplicated or reordered, and any replica restart at any
  step, and its safety is proved for every run.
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

  laws "crashes" do
    Vsr.Laws.Setup.declarations()

    def vsr([replica]), do: replica.state.vsr.replica

    def replicas(servers), do: Enum.map([servers.r0, servers.r1, servers.r2], &%{state: vsr(&1)})

    def safe?(replica),
      do:
        Properties.log_well_formed?(replica.vsr.replica) and
          Properties.executed_prefix?(replica.vsr.replica)

    # Crashes: two turns, each a write, a timeout, or crashing or recovering
    # any set of replicas at once, so up to all three are down together.
    # A crashed replica loses everything sent to it until it recovers from
    # its disk.
    server_law crashes,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [
        clients:
          {Vsr.Laws.NemesisClient,
           timeouts: [:r0, :r1, :r2], faults: [:r0, :r1, :r2], fault_kinds: [:crash, :recover]}
      ],
      instances: 1,
      turns: 2,
      invariants: [r0: safe?(state), r1: safe?(state), r2: safe?(state)],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match_longest?(replicas(servers), clients.clients),
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """

    # Partitions: as `crashes`, but the cut-off replicas keep their state
    # and timers, losing only the VSR messages sent to them until healed.
    server_law partitions,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [
        clients:
          {Vsr.Laws.NemesisClient,
           timeouts: [:r0, :r1, :r2], faults: [:r0, :r1, :r2], fault_kinds: [:isolate, :heal]}
      ],
      instances: 1,
      turns: 2,
      invariants: [r0: safe?(state), r1: safe?(state), r2: safe?(state)],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match_longest?(replicas(servers), clients.clients),
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """
  end
end
