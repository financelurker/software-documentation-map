# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ObjectsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Objects

  @future "java.util.concurrent.CompletableFuture"
  @to "Ljava/util/function/"
  @combine "#{@future}#thenCombine(Ljava/util/concurrent/CompletionStage;#{@to}BiFunction;)L#{@future};"
  @lambda %{"kind" => "call", "lambda" => true, "method" => "a.Run#lambda$0(La/P;La/P;)La/P;"}

  # What the lambda at node 0 receives in a method with these nodes, where
  # its code returns `value`.
  defp receives(nodes, value \\ nil) do
    method = fn name, descriptor, nodes ->
      flow = %{"nodes" => nodes, "edges" => [], "truncated" => false}
      %{name: name, descriptor: descriptor, access: ["static"], control_flow: flow}
    end

    returned = [%{"kind" => "return", "value" => value}]
    run = method.("run", "()V", [@lambda | nodes])
    code = method.("lambda$0", "(La/P;La/P;)La/P;", returned)
    classes = for name <- ~w(a.A a.B), do: %{name: name, fields: [], methods: []}

    [run | _] =
      hd(Objects.mark([%{name: "a.Run", fields: [], methods: [run, code]} | classes])).methods

    hd(run.control_flow["nodes"])["receives"]
  end

  defp call(method, on, from),
    do: %{"kind" => "call", "method" => method, "on" => on, "from" => from}

  defp made(class), do: %{"kind" => "create", "class" => class, "method" => class <> "#<init>()V"}
  defp at(i), do: %{"node" => i}
  defp parameter(i), do: %{"parameter" => i}

  test "each parameter gets what the method of the JDK gives it" do
    assert receives([call(@combine, parameter(0), [parameter(1), at(0)])]) ==
             [parameter(0), parameter(1)]

    for_each = "java.util.Map#forEach(#{@to}BiConsumer;)V"
    assert receives([call(for_each, parameter(0), [at(0)])]) == [nil, parameter(0)]

    failed = "#{@future}#exceptionally(#{@to}Function;)L#{@future};"
    assert receives([call(failed, parameter(0), [at(0)])]) == [nil]
  end

  test "a collection that the method fills gives the objects in it" do
    add = "java.util.List#add(Ljava/lang/Object;)Z"
    sort = "java.util.List#sort(Ljava/util/Comparator;)V"

    nodes = [
      made("java.util.ArrayList"),
      made("a.A"),
      call(add, at(1), [at(2)]),
      made("a.B"),
      call(add, at(1), [at(4)]),
      call(sort, at(1), [at(0)])
    ]

    both = %{"one_of" => [at(2), at(4)]}
    assert receives(nodes) == [both, both]
  end

  test "a future that nothing completes gives nothing" do
    either =
      "#{@future}#applyToEither(Ljava/util/concurrent/CompletionStage;#{@to}Function;)L#{@future};"

    assert receives([made(@future), call(either, parameter(0), [at(1), at(0)])]) ==
             [parameter(0)]

    assert receives([made(@future), made(@future), call(either, at(1), [at(2), at(0)])]) ==
             [nil]
  end

  test "reduce gives the start, or what the function returned before" do
    reduce =
      "java.util.stream.Stream#reduce(Ljava/lang/Object;#{@to}BinaryOperator;)Ljava/lang/Object;"

    nodes = [made("a.A"), call(reduce, parameter(0), [at(1), at(0)])]

    assert receives(nodes, parameter(0)) == [at(1), parameter(0)]
    # It returns an element that is not known, or something else.
    assert receives(nodes, parameter(1)) == [nil, parameter(0)]
    assert receives(nodes, nil) == [nil, parameter(0)]
  end

  test "nothing is said of a lambda that another call gets too, or that no known method gets" do
    combine = call(@combine, parameter(0), [parameter(1), at(0)])
    other = call("b.Lib#take(#{@to}BiFunction;)V", nil, [at(0)])

    assert receives([combine, other]) == [nil, nil]
    assert receives([other]) == nil
  end
end
