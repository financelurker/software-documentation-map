# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryConcurrentTest do
  use ExUnit.Case, async: true

  alias SdmapCore.Query
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp method(name, nodes) do
    nodes = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "return"}, %{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}

    Element.new("function", "app", "o.Shop##{name}()V",
      name: name,
      attributes: %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
    )
  end

  defp call(method, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method}, more)

  defp lambda(name), do: call("o.Shop##{name}()V", %{"lambda" => true})

  defp starts(i, more \\ %{}),
    do: call("pool", Map.merge(%{"from" => [%{"node" => i}], "parallel" => true}, more))

  defp waits(on), do: call("wait", %{"waits_for" => on})

  # The chain of a request whose method has `nodes` and calls the methods
  # `a`, `b` and `c`, which each write the table of their name, and `helper`:
  # each contract with what is `then` and `while`.
  defp chain(nodes, more \\ {[], []}) do
    contract = fn type, technology, name ->
      attribute = Contract.attribute(Contract.concept(type), technology, nil, name)

      Element.new(type, "app", Contract.key(technology, nil, name),
        name: name,
        attributes: %{"contract" => attribute}
      )
    end

    post = contract.("operation", "http", "POST /orders")
    tables = for t <- ~w(a b c), do: contract.("dataset", "sql", t)
    writers = for t <- ~w(a b c), do: method(t, [call("jdbc")])
    helper = method("helper", [lambda("a"), starts(1)])
    place = method("place", nodes)
    {elements, links} = more

    called = for m <- [helper | writers], Enum.any?(nodes, &(&1["method"] == m.key)), do: m

    links =
      [Link.new("exposes", place.id, post.id), Link.new("calls", helper.id, hd(writers).id)] ++
        for(m <- called, do: Link.new("calls", place.id, m.id)) ++
        for({m, t} <- Enum.zip(writers, tables), do: Link.new("writes", m.id, t.id)) ++ links

    elements = [post, place, helper | tables ++ writers] ++ elements
    {:ok, _, page} = Query.chain(elements, links, "POST /orders", abstract: fn _ -> nil end)

    for %{link: %{type: "writes"}} = step <- page.items,
        do: {step.element.name, step.then && step.then.name, names(step.while)}
  end

  defp names(uses), do: Enum.map(uses, &if(is_binary(&1), do: &1, else: &1.name))

  test "what a method starts and does not wait for may still run" do
    assert chain([lambda("a"), starts(1), call("o.Shop#b()V")]) ==
             [{"a", nil, []}, {"b", nil, ["a"]}]
  end

  test "what the method has waited for is done" do
    assert chain([lambda("a"), starts(1), call("o.Shop#b()V"), waits([2]), call("o.Shop#c()V")]) ==
             [{"a", nil, []}, {"b", nil, ["a"]}, {"c", "b", []}]

    assert chain([lambda("a"), starts(1), waits([2]), call("o.Shop#b()V")]) ==
             [{"a", nil, []}, {"b", "a", []}]
  end

  test "a callback comes after what it follows, and beside the method" do
    nodes = [lambda("a"), starts(1), lambda("b"), starts(3, waits([2])), call("o.Shop#c()V")]
    assert chain(nodes) == [{"a", nil, []}, {"b", "a", []}, {"c", nil, ["a", "b"]}]
  end

  test "tasks that one call starts and waits for run beside each other" do
    nodes = [
      lambda("a"),
      lambda("b"),
      call("invokeAll", %{"from" => [%{"node" => 1}, %{"node" => 2}]})
      |> Map.merge(%{"parallel" => true, "waits_for" => [3]}),
      call("o.Shop#c()V")
    ]

    assert chain(nodes) == [{"a", nil, []}, {"b", nil, ["a"]}, {"c", "b", []}]
  end

  test "what a helper method starts runs on behind it, unless its caller waits" do
    helper = call("o.Shop#helper()V")
    assert chain([helper, call("o.Shop#b()V")]) == [{"a", nil, []}, {"b", nil, ["a"]}]

    assert chain([helper, waits([1]), call("o.Shop#b()V")]) == [{"a", nil, []}, {"b", "a", []}]
  end

  test "a call that a framework runs asynchronously runs beside its caller" do
    async =
      Element.new("component", "app", "aspect async",
        name: "Asynchronous execution",
        attributes: %{"aspect" => %{"concerns" => ["async"]}}
      )

    a = method("a", [call("jdbc")])
    intercepts = Link.new("intercepts", async.id, a.id, %{"phase" => "around"})

    assert chain([call(a.key), call("o.Shop#b()V")], {[async], [intercepts]}) ==
             [{"a", nil, []}, {"b", nil, ["a"]}]
  end
end
