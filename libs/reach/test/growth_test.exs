# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.GrowthTest do
  # Counts the calls of the functions of a module, in every process.
  use ExUnit.Case, async: false

  alias SdmapReach.{Dispatch, Passing}
  alias SdmapSdk.{Element, Link}

  test "the targets of n callers of an interface with n implementations grow with n" do
    assert growth(&interface/1) < 2.5
  end

  test "what n subclasses run of a method of their super class grows with n" do
    assert growth(&super_class/1) < 2.5
  end

  test "the objects of n calls on what n callers hand over grow with n" do
    assert growth(&handed/1, Passing, &Passing.find(&1, [])) < 2.5
  end

  test "for which of n classes a link holds at n calls grows with n" do
    links = &(&1 |> inherited() |> elem(1))
    find = &Passing.find(&1, links.(map_size(&1.classes) - 2))
    assert growth(&inherited/1, Passing, find) < 2.5
  end

  # How many times as many function calls 200 classes take as 100.
  defp growth(map, module \\ Dispatch, find \\ nil),
    do: count(map.(200), module, find) / count(map.(100), module, find)

  defp count({elements, links}, module, find) do
    # Only the functions of a loaded module are counted.
    Code.ensure_loaded!(module)
    functions = {module, :_, :_}
    :erlang.trace_pattern(functions, true, [:call_count])

    try do
      index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
      reached = if find, do: find.(index), else: Dispatch.reached(index, elements)
      assert map_size(reached) > 0
      _ = Dispatch.variants(index)

      Enum.sum_by(module.module_info(:functions), fn {name, arity} ->
        {:call_count, n} = :erlang.trace_info({module, name, arity}, :call_count)
        n
      end)
    after
      :erlang.trace_pattern(functions, false, [:call_count])
    end
  end

  # Base.run(), which n classes inherit, with n methods that call it on an
  # object that the map does not place, and an aspect for all of them.
  defp inherited(n) do
    base = class("x.Base")
    run = method(base, "run")
    heirs = for i <- 1..n, do: class("x.Heir#{i}", %{"super" => "x.Base"})
    user = class("x.User")
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true}

    callers =
      for i <- 1..n,
          do: method(user, "go#{i}", %{"control_flow" => %{"nodes" => [call]}})

    objects = [base | heirs] |> Enum.map(& &1.key) |> Enum.sort()

    link =
      Link.new("intercepts", run.id, run.id, %{
        "mechanism" => "proxy",
        "scope" => %{"objects" => objects}
      })

    calls = for c <- callers, do: Link.new("calls", c.id, run.id, %{"dispatch" => true})
    {[base, run, user] ++ heirs ++ callers, [link | calls]}
  end

  # Port.run() with n classes that implement it, and n that call it on an
  # object that the map does not place.
  defp interface(n) do
    port = class("x.Port", %{"kind" => "interface"})
    run = method(port, "run", %{"access" => ["public", "abstract"]})

    implementing =
      for i <- 1..n do
        c = class("x.Port#{i}", %{"interfaces" => ["x.Port"]})
        {c, method(c, "run")}
      end

    calling =
      for i <- 1..n do
        c = class("x.Caller#{i}")
        {c, method(c, "go", calls(run, %{}))}
      end

    links = for {_, m} <- implementing, do: Link.new("implements", m.id, run.id)
    {[port, run | pairs(implementing ++ calling)], links}
  end

  # Base.go() calls step() on `this`, which n subclasses override.
  defp super_class(n) do
    base = class("x.Base", %{"access" => ["public", "abstract"]})
    step = method(base, "step", %{"access" => ["protected", "abstract"]})
    go = method(base, "go", calls(step, %{"this" => true}))

    below =
      for i <- 1..n do
        c = class("x.Sub#{i}", %{"super" => "x.Base"})
        {c, method(c, "step")}
      end

    links = for {_, m} <- below, do: Link.new("overrides", m.id, step.id)
    {[base, step, go | pairs(below)], links}
  end

  # Base.go() calls step() on its object and on what a private method gets,
  # which n methods call with `this`; that one makes n calls on it.
  defp handed(n) do
    base = class("x.Base")
    step = method(base, "step", %{"access" => ["public"]})
    on = %{"kind" => "call", "method" => step.key, "on" => %{"parameter" => 0}}

    nodes = [%{"kind" => "initial"} | List.duplicate(on, n)]

    all =
      Element.new("function", "s", "x.Base#all(Lx/Base;)V",
        name: "all(Base)",
        parent: base.id,
        attributes: %{"access" => ["private"], "control_flow" => %{"nodes" => nodes}}
      )

    callers =
      for i <- 1..n,
          do: method(base, "go#{i}", calls(all, %{"from" => [%{"this" => true}]}))

    sub = class("x.Sub", %{"super" => "x.Base"})
    own = method(sub, "step")

    links = [
      Link.new("overrides", own.id, step.id)
      | for(m <- callers, do: Link.new("calls", m.id, all.id))
    ]

    {[base, sub, step, own, all | callers], links}
  end

  defp pairs(list), do: Enum.flat_map(list, &Tuple.to_list/1)

  defp calls(called, more) do
    call = Map.merge(%{"kind" => "call", "method" => called.key, "dispatch" => true}, more)
    %{"control_flow" => %{"nodes" => [%{"kind" => "initial"}, call]}}
  end

  defp class(key, attributes \\ %{}),
    do: Element.new("unit", "s", key, name: key, attributes: attributes)

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "s", "#{class.key}##{name}()V",
      name: "#{name}()",
      parent: class.id,
      attributes: attributes
    )
  end
end
