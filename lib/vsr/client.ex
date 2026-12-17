defmodule Vsr.Client do
  @moduledoc """
  The client-side proxy of SPECIFICATION.md §5.7.

  A `Vsr.Client` process stands for one client. It records the
  configuration, the view it believes is current, its client id and its
  current request number, and it:

    * has at most one request outstanding: requests made while one is
      outstanding wait their turn, in order;
    * gives each request a request number larger than the last;
    * sends the REQUEST to the primary of the view it believes is current;
    * if no timely REPLY arrives, re-sends the request, with the same request
      number, to all replicas, and keeps doing so until a REPLY arrives;
    * learns the current view from each REPLY, and discards REPLYs that are
      not for its outstanding request.

  ## Options

    * `:replicas` (required) — the node ids of the group, as the replicas
      know them
    * `:client_id` — the client id, which is also where replicas send REPLY
      (`c:VsrServer.send_reply/3`). Defaults to the client's pid, which the
      default `send_reply/3` sends to.
    * `:send` — a function `(node_id, message)` that delivers a REQUEST to a
      replica. Defaults to sending `{:"$vsr", message}` to the node id as a
      process or registered name, as the default `c:VsrServer.send_vsr/3`
      does; a name that is not registered loses the message.
    * `:recover` — whether to fetch the latest request number from the
      replicas before the first request (see below). Defaults to `true` when
      `:client_id` is given, `false` otherwise.
    * `:view` — the view the client believes is current (default 0)
    * `:retry_interval` — milliseconds to wait for a REPLY before re-sending
      to all replicas (default 1000)
    * `:name` — a name to register the client under

  ## Client ids and restarts

  SPECIFICATION.md §8.1 has a client that restarts continue with a request
  number larger than any it used: it fetches its latest request number from
  the replicas and adds 2. A client that recovers sends
  `Vsr.Message.GetRequestNumber` to every replica, re-sending each
  `retry_interval`, until `f + 1` different replicas have answered with
  `Vsr.Message.RequestNumber`. Requests made meanwhile wait.

  The largest of `f + 1` answers is at least the number of any request that
  committed: a committed request is in the log, and so in the client table,
  of `f + 1` replicas, and committed requests are never removed from either.
  Any `f + 1` replicas include one of those. A request sent before the crash
  that had not committed is the client's only outstanding one, numbered at
  most one more, so adding 2 skips past it.

  A client whose id is its pid restarts with a new id, so it need not
  recover.
  """

  use GenServer

  alias Vsr.Configuration
  alias Vsr.Message.GetRequestNumber
  alias Vsr.Message.Reply
  alias Vsr.Message.Request
  alias Vsr.Message.RequestNumber

  defstruct [
    :replicas,
    :client_id,
    :send,
    :retry_interval,
    view: 0,
    request_number: 0,
    outstanding: nil,
    waiting: [],
    timer: nil,
    # While recovering, the answers so far, replica => request number; nil once recovered.
    recovering: nil
  ]

  @doc "Starts a linked client. See the module documentation for the options."
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, Keyword.take(opts, [:name]))

  @doc "Starts an unlinked client. See the module documentation for the options."
  def start(opts), do: GenServer.start(__MODULE__, opts, Keyword.take(opts, [:name]))

  @doc "Stops a client."
  def stop(client), do: GenServer.stop(client)

  @doc """
  Sends `operation` to the group and returns its result, once the primary
  has executed it.
  """
  def request(client, operation, timeout \\ :infinity),
    do: GenServer.call(client, {:request, operation}, timeout)

  @impl true
  def init(opts) do
    state = %__MODULE__{
      replicas: Keyword.fetch!(opts, :replicas),
      client_id: Keyword.get(opts, :client_id, self()),
      send: Keyword.get(opts, :send, &send_to_process/2),
      view: Keyword.get(opts, :view, 0),
      retry_interval: Keyword.get(opts, :retry_interval, 1000)
    }

    if Keyword.get(opts, :recover, Keyword.has_key?(opts, :client_id)),
      do: {:ok, ask_request_number(%{state | recovering: %{}})},
      else: {:ok, state}
  end

  @impl true
  def handle_call({:request, operation}, from, state) do
    {:noreply, send_next(%{state | waiting: state.waiting ++ [{operation, from}]})}
  end

  @impl true
  def handle_info(
        {:"$vsr_reply", %Reply{request_number: request_number} = reply},
        %{outstanding: {%Request{request_number: request_number}, from}} = state
      ) do
    GenServer.reply(from, reply.result)
    if state.timer, do: Process.cancel_timer(state.timer)

    state = %{state | view: max(state.view, reply.view), outstanding: nil, timer: nil}
    {:noreply, send_next(state)}
  end

  # A duplicate REPLY, or one for a request that was already answered.
  def handle_info({:"$vsr_reply", %Reply{}}, state), do: {:noreply, state}

  def handle_info({:"$vsr_reply", %RequestNumber{} = answer}, %{recovering: answers} = state)
      when is_map(answers) do
    answers = Map.put(answers, answer.replica, answer.request_number)

    if map_size(answers) > div(length(state.replicas) - 1, 2) do
      if state.timer, do: Process.cancel_timer(state.timer)
      # The next request is numbered the largest answer plus 2.
      latest = answers |> Map.values() |> Enum.max()
      state = %{state | recovering: nil, timer: nil, request_number: latest + 1}
      {:noreply, send_next(state)}
    else
      {:noreply, %{state | recovering: answers}}
    end
  end

  # An answer that came after recovery finished.
  def handle_info({:"$vsr_reply", %RequestNumber{}}, state), do: {:noreply, state}

  def handle_info(:ask_request_number, %{recovering: answers} = state) when is_map(answers),
    do: {:noreply, ask_request_number(state)}

  def handle_info(:ask_request_number, state), do: {:noreply, state}

  def handle_info(
        {:retry, request_number},
        %{outstanding: {%Request{request_number: request_number} = request, _from}} = state
      ) do
    Enum.each(state.replicas, &state.send.(&1, request))
    {:noreply, %{state | timer: schedule_retry(state, request_number)}}
  end

  # A retry for a request that has since been answered.
  def handle_info({:retry, _request_number}, state), do: {:noreply, state}

  defp ask_request_number(state) do
    message = %GetRequestNumber{client_id: state.client_id}
    Enum.each(state.replicas, &state.send.(&1, message))
    %{state | timer: Process.send_after(self(), :ask_request_number, state.retry_interval)}
  end

  defp send_next(%{recovering: answers} = state) when is_map(answers), do: state

  defp send_next(%{outstanding: nil, waiting: [{operation, from} | waiting]} = state) do
    request_number = state.request_number + 1

    request = %Request{
      operation: operation,
      client_id: state.client_id,
      request_number: request_number
    }

    state.send.(Configuration.primary(state.replicas, state.view), request)

    %{
      state
      | request_number: request_number,
        outstanding: {request, from},
        waiting: waiting,
        timer: schedule_retry(state, request_number)
    }
  end

  defp send_next(state), do: state

  defp schedule_retry(state, request_number),
    do: Process.send_after(self(), {:retry, request_number}, state.retry_interval)

  @doc """
  The default `:send`: delivers `{:"$vsr", message}` to `node_id` as a
  process or registered name. A name that is not registered loses the message.
  """
  def send_to_process(node_id, message) when is_pid(node_id),
    do: send(node_id, {:"$vsr", message})

  def send_to_process(node_id, message) do
    case GenServer.whereis(node_id) do
      nil -> :ok
      pid -> send(pid, {:"$vsr", message})
    end
  end
end
