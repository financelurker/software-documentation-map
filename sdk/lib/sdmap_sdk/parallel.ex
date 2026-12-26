# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Parallel do
  @moduledoc """
  Work of a plugin in processes of its own, with the result it would have
  in one: what the work raises, throws or exits with is raised, thrown or
  exited with in the calling process. If several items fail, it is always
  the first one in their order, whichever failed first.

  Use it instead of `Task`: a crash in a task ends the calling process
  too, and logs what the task was given.
  """

  @opaque task :: Task.t()

  @doc """
  Maps `fun` over `items` at the same time and returns a stream of the
  results in the order of the items. Option `max_concurrency` is the number
  of items worked on at once, by default the number of schedulers.

      iex> [1, 2, 3] |> SdmapSdk.Parallel.stream(&(&1 * 2)) |> Enum.to_list()
      [2, 4, 6]
  """
  @spec stream(Enumerable.t(item), (item -> result), max_concurrency: pos_integer()) ::
          Enumerable.t(result)
        when item: term(), result: term()
  def stream(items, fun, opts \\ []) do
    items
    |> Task.async_stream(&caught(fn -> fun.(&1) end), [ordered: true, timeout: :infinity] ++ opts)
    |> Stream.map(fn {:ok, result} -> unwrap(result) end)
  end

  @doc """
  Starts `fun` beside the calling process; `await/1` gives its result.

      iex> task = SdmapSdk.Parallel.async(fn -> 1 + 1 end)
      iex> SdmapSdk.Parallel.await(task)
      2
  """
  @spec async((-> term())) :: task()
  def async(fun), do: Task.async(fn -> caught(fun) end)

  @doc "Waits for what `async/1` started and returns its result."
  @spec await(task()) :: term()
  def await(task), do: task |> Task.await(:infinity) |> unwrap()

  defp caught(fun) do
    {:done, fun.()}
  catch
    kind, reason -> {:failed, kind, reason, __STACKTRACE__}
  end

  defp unwrap({:done, result}), do: result
  defp unwrap({:failed, kind, reason, stacktrace}), do: :erlang.raise(kind, reason, stacktrace)
end
