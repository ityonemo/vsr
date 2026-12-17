defmodule Vsr.Laws.RefinedServer do
  @moduledoc """
  A `VsrServer` replica that checks, after each callback, that what the
  callback did is a sequence of steps of the Lean model `Vrr`
  (`Vsr.Laws.Refinement`). The laws start replicas through it.

  It runs `VsrServer`'s callbacks on the state it wraps, unchanged, and
  learns what they sent from `Vsr.LawKv.send_vsr/3`, which records each
  message in the process dictionary. A callback that is no model step ends
  the replica with `{:refinement, step}`, where `step` holds the event, the
  abstract states before and after, and the messages sent, which the
  schedule Lynx reports shows.

  ## Restarts

  The message `:law_restart` crashes and restarts the replica in place, as
  `SPECIFICATION.md` §8 (correction) describes: everything in memory is lost,
  and `VsrServer.init/1` restarts it from its disk. The disk is the log,
  which `Vsr.LawKv` keeps durable by substitution (CONFORMANCE.md §0.2), and
  the state the replica last wrote with `persist_state/2`. The mailbox is
  kept, which is a delay of those messages. In the model a restart changes
  nothing (`Vrr.restart`), so the check is that the abstract state is the
  same after it.

  ## Network faults

  Lynx loses no message, and delivers the messages between two processes in
  the order they were sent. The protocol must tolerate a network that loses,
  duplicates and reorders them (SPECIFICATION.md §1), so the message
  `{:law_fault, kind}` makes the replica treat the next VSR message it
  receives as the network would:

    * `:drop` — lose it
    * `:duplicate` — handle it twice
    * `:delay` — hold it until the following VSR message has been handled,
      then handle it; if none follows, it is lost

  Two more faults last until they are undone, so that any number of messages
  can be lost in a row:

    * `:crash` — the replica is down: it handles nothing until `:recover`,
      which restarts it from its disk as `:law_restart` does. Every message,
      timeout and request that reaches it meanwhile is lost, as is anything
      in its mailbox.
    * `:isolate` — the network cuts the replica off: it loses every VSR
      message it receives until `:heal`, but keeps its state and its timers.

  Lynx explores where the fault lands among the replica's deliveries, so
  every message can meet each fault. Every message that is handled is
  checked as any other. A lost message is no step; a duplicate is a message
  already in the model's network, which only ever grows.
  """

  use GenServer

  alias Vsr.Laws.Refinement

  # `fault` is nil, a pending fault kind, or `{:holding, info}` while delaying.
  # `down` is false, `:crashed` or `:isolated`.
  defstruct [:vsr, :args, fault: nil, down: false, known: %{}]

  @impl true
  def init({module, opts} = args) do
    {:ok, vsr} = VsrServer.init({module, opts})
    initial = %{view: 0, status: :normal, log: [], commit: 0, lnv: 0, dvc_sent: false}

    if Refinement.abstract(vsr.replica) != initial,
      do: exit({:refinement, %{event: :init, post: Refinement.abstract(vsr.replica)}})

    {:ok, %__MODULE__{vsr: vsr, args: args}}
  end

  # A crashed replica answers nothing; the caller's timeout gives up on it.
  @impl true
  def handle_call(_request, _from, %{down: :crashed} = state), do: {:noreply, state}

  def handle_call(request, from, state) do
    start()

    case VsrServer.handle_call(request, from, state.vsr) do
      {:reply, reply, vsr} -> {:reply, reply, check(state, vsr, {:call, request})}
      {:noreply, vsr} -> {:noreply, check(state, vsr, {:call, request})}
    end
  end

  @impl true
  def handle_info({:law_fault, :crash}, state), do: {:noreply, %{state | down: :crashed}}

  def handle_info({:law_fault, :recover}, %{down: :crashed} = state),
    do: {:noreply, restart(%{state | down: false})}

  def handle_info({:law_fault, :isolate}, %{down: false} = state),
    do: {:noreply, %{state | down: :isolated}}

  def handle_info({:law_fault, :heal}, %{down: :isolated} = state),
    do: {:noreply, %{state | down: false}}

  # Recovering a replica that is up, or healing one that is not isolated,
  # changes nothing.
  def handle_info({:law_fault, kind}, state) when kind in [:recover, :isolate, :heal],
    do: {:noreply, state}

  # Everything that reaches a crashed replica is lost.
  def handle_info(_message, %{down: :crashed} = state), do: {:noreply, state}

  def handle_info({:"$vsr", _}, %{down: :isolated} = state), do: {:noreply, state}

  def handle_info(:law_restart, state), do: {:noreply, restart(state)}

  def handle_info({:law_fault, kind}, state) when kind in [:drop, :duplicate, :delay],
    do: {:noreply, %{state | fault: kind}}

  def handle_info({:"$vsr", _}, %{fault: :drop} = state),
    do: {:noreply, %{state | fault: nil}}

  def handle_info({:"$vsr", _} = info, %{fault: :duplicate} = state),
    do: {:noreply, %{state | fault: nil} |> deliver(info) |> deliver(info)}

  def handle_info({:"$vsr", _} = info, %{fault: :delay} = state),
    do: {:noreply, %{state | fault: {:holding, info}}}

  def handle_info({:"$vsr", _} = info, %{fault: {:holding, held}} = state),
    do: {:noreply, %{state | fault: nil} |> deliver(info) |> deliver(held)}

  def handle_info({:"$vsr", _} = info, state), do: {:noreply, deliver(state, info)}

  def handle_info(message, state) do
    start()
    {:noreply, vsr} = VsrServer.handle_info(message, state.vsr)
    {:noreply, check(state, vsr, {:info, message})}
  end

  defp restart(state) do
    Process.put(:law_log, state.vsr.log)
    start()
    {:ok, vsr} = VsrServer.init(state.args)
    check(%{state | fault: nil}, vsr, :restart)
  end

  defp deliver(state, {:"$vsr", message} = info) do
    start()
    received = Refinement.message(message, state.vsr.replica.node_id)
    state = %{state | known: Refinement.learn(state.known, received)}
    {:noreply, vsr} = VsrServer.handle_info(info, state.vsr)
    check(state, vsr, {:info, info}, [received])
  end

  defp start, do: Process.put(:law_outbox, [])

  defp check(state, vsr, event, received \\ []) do
    sent = Enum.map(Process.get(:law_outbox), fn {to, m} -> Refinement.message(m, to) end)
    pre = Refinement.abstract(state.vsr.replica)
    post = Refinement.abstract(vsr.replica)

    step = %{
      config: Refinement.config(vsr.replica),
      pre: pre,
      post: post,
      sent: sent,
      known: received ++ Refinement.messages(state.known)
    }

    ok =
      if event == :restart,
        do: pre == post and sent == [],
        else: Refinement.refines?(step)

    # The run ends here, and the exit reason in the schedule Lynx reports
    # shows the step.
    if not ok, do: exit({:refinement, %{event: event, pre: pre, post: post, sent: sent}})

    %{state | vsr: vsr, known: Refinement.forget(state.known, vsr.replica.view_number)}
  end
end
