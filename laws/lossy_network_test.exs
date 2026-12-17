defmodule Vsr.Laws.LossyNetworkTest do
  @moduledoc """
  Laws for three replicas on a network that loses, duplicates and reorders
  messages (SPECIFICATION.md §1). Lynx itself delivers every message, in
  order per pair; a nemesis client makes a replica drop, duplicate or delay
  the next VSR message it receives (`Vsr.Laws.RefinedServer`, "Network
  faults"), at any point of the run.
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

  laws "lossy network" do
    Vsr.Laws.Setup.declarations()

    def vsr([replica]), do: replica.state.vsr

    def replicas(servers), do: Enum.map([servers.r0, servers.r1, servers.r2], &%{state: vsr(&1)})

    def safe?(replica),
      do:
        Properties.log_well_formed?(replica.vsr) and
          Properties.executed_prefix?(replica.vsr)

    # Normal operation, three turns, each a write to the primary or a fault
    # at any replica. A lost PREPARE followed by a later one leaves a backup
    # a gap, which it fills by state transfer (§7); a lost PREPARE-OK or
    # COMMIT delays commitment; duplicates and reorderings of each.
    server_law lossy_normal_operation,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [
        clients: {Vsr.Laws.NemesisClient, faults: [:r0, :r1, :r2], targets: [:r0]}
      ],
      instances: 1,
      turns: 3,
      invariants: [r0: safe?(state), r1: safe?(state), r2: safe?(state)],
      ensures:
        Properties.agreement?(replicas(servers)) and
          Properties.replies_match_longest?(replicas(servers), clients.clients) and
          Properties.at_most_once?(vsr(servers.r0)),
      # VsrServer enumerates maps, whose order only compiled code computes.
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """

    # View changes on a lossy network: two turns, each a fault or the
    # timeout of any replica, so the view-change messages (START-VIEW-CHANGE,
    # DO-VIEW-CHANGE, START-VIEW) are lost, duplicated or reordered.
    server_law lossy_view_change,
      servers: [r0: @r0, r1: @r1, r2: @r2],
      clients: [
        clients:
          {Vsr.Laws.NemesisClient,
           timeouts: [:r0, :r1, :r2], faults: [:r0, :r1, :r2], writes: false}
      ],
      instances: 1,
      turns: 2,
      invariants: [r0: safe?(state), r1: safe?(state), r2: safe?(state)],
      ensures: Properties.agreement?(replicas(servers)),
      trust: :native,
      proof: ~LEAN"""
      first | lynx_check (depth := 64) | lynx_counterexample (depth := 64)
      """
  end
end
