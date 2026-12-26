# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.ConcurrentTest do
  # Counts the calls of the functions of the module, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.Concurrent
  alias SdmapSdk.Element

  defp read(nodes), do: Concurrent.read(%{"nodes" => nodes})
  defp starts(more \\ %{}), do: Map.put(more, "parallel", true)
  defp waits(on), do: %{"waits_for" => on}

  test "a node runs beside the method until a node waits for it" do
    p = read([%{}, starts(), %{}, waits([1]), waits([1])])

    assert Concurrent.parallel?(p, 1)
    refute Concurrent.parallel?(p, 2)
    assert Concurrent.ends(p, 1) == 3
    assert Concurrent.ends(p, 2) == nil
    assert Concurrent.ends(p, :none) == nil
  end

  test "who waits for a callback waits for what comes before it too" do
    p = read([%{}, starts(), starts(waits([1])), starts(waits([2])), %{}, waits([3])])

    assert for(i <- 1..3, do: Concurrent.ends(p, i)) == [5, 5, 5]
    assert Concurrent.follows(p, 3) == MapSet.new([1, 2])
    assert Concurrent.follows(p, 1) == MapSet.new()
  end

  test "a call that waits for its own tasks ends them" do
    p = read([%{}, starts(waits([1])), %{}])
    assert Concurrent.parallel?(p, 1)
    assert Concurrent.ends(p, 1) == 1
  end

  test "a flow without nodes has nothing in parallel" do
    refute Concurrent.parallel?(Concurrent.read(nil), 1)
  end

  test "only a framework with the concern async lets a call run beside the caller" do
    attributes = %{"aspect" => %{"concerns" => ["async"]}}

    assert Concurrent.async?(
             Element.new("component", "app", "aspect async", attributes: attributes)
           )

    refute Concurrent.async?(Element.new("component", "app", "aspect async"))
    refute Concurrent.async?(Element.new("function", "app", "a.B#c()V", attributes: attributes))
    refute Concurrent.async?(nil)
  end

  test "reading grows with the nodes" do
    # Each callback follows the one before it, and each has its own wait.
    flow = fn n ->
      chain = for i <- 1..n, do: starts(if(i > 1, do: waits([i - 1]), else: %{}))
      [%{}] ++ chain ++ for(i <- 1..n, do: waits([i]))
    end

    assert calls(fn -> read(flow.(400)) end) / calls(fn -> read(flow.(200)) end) < 2.5
  end

  defp calls(run) do
    :erlang.trace_pattern({Concurrent, :_, :_}, true, [:call_count, :local])

    try do
      :erlang.trace(self(), true, [:call])
      run.()

      Enum.sum_by(Concurrent.module_info(:functions), fn {name, arity} ->
        case :erlang.trace_info({Concurrent, name, arity}, :call_count) do
          {:call_count, n} when is_integer(n) -> n
          _ -> 0
        end
      end)
    after
      :erlang.trace(self(), false, [:call])
      :erlang.trace_pattern({Concurrent, :_, :_}, false, [:call_count, :local])
    end
  end
end
