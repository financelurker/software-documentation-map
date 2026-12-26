# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Isolated do
  @moduledoc """
  Runs plugins so that none of them can end the build. Whatever ends the
  call, such as an exception, a `throw`, an `exit` or the crash of a process
  that the plugin started, comes back as a message.

  The plugin runs in the calling process, which meanwhile traps exits. In
  a process of its own it would get a copy of all that was found so far,
  and each garbage collection there would go through that copy.

  The message names no value that was thrown or exited with: it may hold
  process ids, which differ in every run, or what the plugin read.
  """

  @type result(value) :: {:ok, value} | {:crashed, message :: String.t()}

  @doc """
  Calls `fun` with `input`. Processes that `fun` leaves behind with a link
  to the calling process are ended.
  """
  @spec run(input, (input -> value)) :: result(value) when input: term(), value: term()
  def run(input, fun) do
    before = links()
    trapped = Process.flag(:trap_exit, true)

    try do
      result = call(fun, input)
      Enum.each(links() -- before, &stop/1)

      case {result, crashes(Map.from_keys(before, true))} do
        {result, []} -> result
        {_result, [reason | _]} -> {:crashed, message(:exit, reason)}
      end
    after
      Process.flag(:trap_exit, trapped)
    end
  end

  @doc """
  Calls `fun` as `run/2` does with each of the inputs. Several are worked
  on at the same time, each in a process of its own, as many as there are
  schedulers. Returns the results in the order of the inputs.
  """
  @spec map([input], (input -> value)) :: [result(value)] when input: term(), value: term()
  def map([input], fun), do: [run(input, fun)]

  def map(inputs, fun) do
    inputs
    |> Task.async_stream(&run(&1, fun), ordered: true, timeout: :infinity)
    |> Enum.map(fn {:ok, result} -> result end)
  end

  defp call(fun, input) do
    {:ok, fun.(input)}
  catch
    :error, reason -> {:crashed, message(:error, {reason, __STACKTRACE__})}
    kind, reason -> {:crashed, message(kind, reason)}
  end

  defp links, do: self() |> Process.info(:links) |> elem(1)

  defp stop(pid) when is_pid(pid) do
    Process.unlink(pid)
    Process.exit(pid, :kill)
  end

  defp stop(_port), do: :ok

  # Takes the exits of the processes that the plugin started out of the
  # mailbox and returns the reasons of those that crashed, the first one
  # first. One that was shut down or killed did not crash: the plugin, or
  # `Task` for it, no longer needed it. The exit of a process that was
  # linked before ends the caller, as it would have without the trap.
  defp crashes(before) do
    receive do
      {:EXIT, _pid, :normal} -> crashes(before)
      {:EXIT, pid, reason} when is_map_key(before, pid) -> exit(reason)
      {:EXIT, _pid, reason} when reason in [:shutdown, :killed] -> crashes(before)
      {:EXIT, _pid, {:shutdown, _}} -> crashes(before)
      {:EXIT, _pid, reason} -> [reason | crashes(before)]
    after
      0 -> []
    end
  end

  defp message(:error, {reason, stacktrace}),
    do: :error |> Exception.normalize(reason, stacktrace) |> Exception.message()

  defp message(:throw, _value), do: "it threw a value"

  # An exit through a linked process or a call such as `Task.await/2` wraps
  # the reason of the process that crashed first.
  defp message(:exit, {reason, {module, function, args}})
       when is_atom(module) and is_atom(function) and is_list(args),
       do: message(:exit, reason)

  defp message(:exit, {{:nocatch, value}, [_ | _]}), do: message(:throw, value)
  defp message(:exit, {_, [{_, _, _, _} | _]} = crash), do: message(:error, crash)
  defp message(:exit, reason) when is_atom(reason), do: "it exited with #{inspect(reason)}"
  defp message(:exit, _reason), do: "it exited"
end
