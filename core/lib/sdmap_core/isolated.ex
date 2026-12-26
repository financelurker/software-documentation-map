# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Isolated do
  @moduledoc """
  Runs plugins so that none of them can end the build: each in a process of
  its own that no link ties to the caller. Whatever ends it, such as an
  exception, a `throw`, an `exit` or the crash of a process it started,
  comes back as a message.

  The message names no value that was thrown or exited with: it may hold
  process ids, which differ in every run, or what the plugin read.
  """

  @type result(value) :: {:ok, value} | {:crashed, message :: String.t()}

  @doc """
  Calls `fun` with `input` in a process of its own. Processes that `fun`
  leaves behind with a link to its own are ended.
  """
  @spec run(input, (input -> value)) :: result(value) when input: term(), value: term()
  def run(input, fun), do: [input] |> map(fun) |> hd()

  @doc """
  Calls `fun` as `run/2` does with each of the inputs, at the same time, as
  many as there are schedulers. Returns the results in the order of the
  inputs.
  """
  @spec map([input], (input -> value)) :: [result(value)] when input: term(), value: term()
  def map(inputs, fun) do
    {:ok, supervisor} = Task.Supervisor.start_link()

    try do
      supervisor
      |> Task.Supervisor.async_stream_nolink(inputs, &call(fun, &1),
        ordered: true,
        timeout: :infinity
      )
      |> Enum.map(fn
        {:ok, result} -> result
        {:exit, reason} -> {:crashed, message(:exit, reason)}
      end)
    after
      Supervisor.stop(supervisor)
    end
  end

  defp call(fun, input) do
    before = links()

    try do
      {:ok, fun.(input)}
    catch
      kind, reason -> {:crashed, message(kind, reason)}
    after
      for pid <- links() -- before, is_pid(pid), do: Process.exit(pid, :kill)
    end
  end

  defp links, do: self() |> Process.info(:links) |> elem(1)

  defp message(:error, reason), do: :error |> Exception.normalize(reason) |> Exception.message()
  defp message(:throw, _value), do: "it threw a value"

  # An exit through a linked process or a call such as `Task.await/2` wraps
  # the reason of the process that crashed first.
  defp message(:exit, {reason, {module, function, args}})
       when is_atom(module) and is_atom(function) and is_list(args),
       do: message(:exit, reason)

  defp message(:exit, {{:nocatch, value}, [_ | _]}), do: message(:throw, value)
  defp message(:exit, {reason, [{_, _, _, _} | _]}), do: message(:error, reason)
  defp message(:exit, reason) when is_atom(reason), do: "it exited with #{inspect(reason)}"
  defp message(:exit, _reason), do: "it exited"
end
