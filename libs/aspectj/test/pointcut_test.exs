# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.PointcutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapAspectJ.Pointcut

  doctest SdmapAspectJ.Pointcut

  @service "com.shop.order.OrderService"
  @api "com.shop.order.OrderApi"

  defp jp(overrides \\ %{}) do
    Map.merge(
      %{
        name: "place",
        parameters: ["java.lang.String", "int"],
        returns: "com.shop.order.Order",
        modifiers: ["public"],
        annotations: [%{"type" => "com.shop.audit.Audited"}],
        bean: "orderService",
        types: %{}
      },
      overrides
    )
  end

  defp types(more) do
    Map.merge(
      %{
        @service => %{
          supertypes: [@service, @api, "java.lang.Object"],
          annotations: [%{"type" => "org.springframework.stereotype.Service"}],
          subtypes: []
        },
        @api => %{
          supertypes: [@api],
          interface: true,
          methods: [{"place", ["java.lang.String", "int"]}],
          subtypes: [@service]
        },
        "java.lang.Object" => %{supertypes: ["java.lang.Object"], methods: []},
        "java.lang.String" => %{
          supertypes: ["java.lang.CharSequence", "java.lang.Object", "java.lang.String"],
          annotations: [],
          final: true
        },
        "java.lang.CharSequence" => %{supertypes: ["java.lang.CharSequence"], interface: true},
        "java.util.List" => %{supertypes: ["java.util.List"], interface: true, subtypes: nil}
      },
      more
    )
  end

  defp m(text, jp \\ jp(), scope \\ %{}, resolve \\ fn _, _, _ -> :error end) do
    {:ok, p} = Pointcut.parse(text)
    match(p, jp, scope, resolve)
  end

  defp match(pointcut, jp, scope \\ %{}, resolve \\ fn _, _, _ -> :error end) do
    types = types(jp.types)

    pointcut
    |> Pointcut.prepare(scope, resolve)
    |> Pointcut.on_class(@service, jp.bean, &types[&1])
    |> Pointcut.match(Pointcut.method(jp))
  end

  test "a method that the class inherits goes by the class that declares it" do
    types =
      Map.new(~w(a.Base a.Sub), fn name ->
        supertypes = Enum.uniq([name, "a.Base", "java.lang.Object"])
        annotations = if name == "a.Sub", do: [%{"type" => "a.Marked"}], else: []
        {name, %{supertypes: supertypes, annotations: annotations, methods: [{"run", []}]}}
      end)

    run = %{name: "run", parameters: [], returns: "void", modifiers: ["public"], annotations: []}

    inherited = fn text ->
      {:ok, p} = Pointcut.parse(text)

      p
      |> Pointcut.prepare(%{}, fn _, _, _ -> :error end)
      |> Pointcut.on_class("a.Sub", "sub", &types[&1], "a.Base")
      |> Pointcut.match(Pointcut.method(run))
    end

    for text <- ["within(a.Base)", "execution(* a.Base.run())", "target(a.Sub)", "bean(sub)"],
        do: assert({text, inherited.(text)} == {text, :yes})

    assert inherited.("@target(a.Marked)") == :yes

    for text <- ["within(a.Sub)", "execution(* a.Sub.run())", "@within(a.Marked)"],
        do: assert({text, inherited.(text)} == {text, :no})
  end

  describe "execution" do
    test "return type, declaring type, name and parameters" do
      assert m("execution(* com.shop..*(..))") == :yes
      assert m("execution(* com.shop..*.*(..))") == :yes
      assert m("execution(* com.shop.*.*(..))") == :no
      assert m("execution(* com.shop.order.*Service.place*(..))") == :yes
      assert m("execution(com.shop.order.Order place(String, int))") == :yes
      assert m("execution(* place(String, ..))") == :yes
      assert m("execution(* place(.., int))") == :yes
      assert m("execution(* place(*, *))") == :yes
      assert m("execution(* place(*))") == :no
      assert m("execution(* place())") == :no
      assert m("execution(void place(..))") == :no
      assert m("execution(* com.other..*(..))") == :no
    end

    test "modifiers, annotations and throws" do
      assert m("execution(public * *(..))") == :yes
      assert m("execution(!public * *(..))") == :no
      assert m("execution(@com.shop.audit.Audited * *(..))") == :yes
      assert m("execution(@com.shop.audit.Other * *(..))") == :no
      assert m("execution(@com.shop.audit.Audited(level = 2) * *(..))") == :maybe
      assert m("execution(* place(..) throws java.io.IOException)") == :maybe

      throwing = jp(%{throws: ["java.io.IOException"]})
      assert m("execution(* place(..) throws java.io.IOException)", throwing) == :yes
      assert m("execution(* place(..) throws !java.io.IOException)", throwing) == :no
      assert m("execution(* place(..) throws java.sql.SQLException)", throwing) == :no
    end

    test "a method belongs to the super-types that declare it; + takes sub-types" do
      assert m("execution(* com.shop.order.OrderApi.*(..))") == :yes
      assert m("execution(* com.shop.order.OrderApi.*(..))", jp(%{name: "own"})) == :no

      generic = jp(%{parameters: ["java.lang.String", "long"]})
      assert m("execution(* com.shop.order.OrderApi.*(..))", generic) == :maybe
      assert m("execution(* com.shop.order.OrderApi+.*(..))") == :yes
      assert m("execution(* java.util.List.*(..))") == :no
    end

    test "simple names resolve to java.lang, primitives and the aspect's package" do
      assert m("execution(Order place(..))", jp(), %{package: "com.shop.order"}) == :yes
      assert m("execution(Order place(..))") == :no

      arrays = jp(%{parameters: ["java.lang.String[]"]})
      assert m("execution(* *(String[]))", arrays) == :yes
      assert m("execution(* *(String...))", arrays) == :no
      assert m("execution(* *(String...))", %{arrays | modifiers: ["varargs"]}) == :yes
      assert m("execution(* *(String[]))", %{arrays | modifiers: ["varargs"]}) == :no
      assert m("execution(* *(String))", arrays) == :no

      raw = jp(%{parameters: ["java.util.List"]})
      strings = jp(%{parameters: ["java.util.List<java.lang.String>"]})
      assert m("execution(* *(java.util.List<String>))", raw) == :no
      assert m("execution(* *(java.util.List<String>))", strings) == :yes
      assert m("execution(* *(java.util.List))", strings) == :yes
    end
  end

  describe "other designators" do
    test "within, @annotation, @within, bean" do
      assert m("within(com.shop..*)") == :yes
      assert m("within(com.shop.order.OrderApi+)") == :yes
      assert m("within(com.other..*)") == :no
      assert m("@annotation(com.shop.audit.Audited)") == :yes
      assert m("@within(org.springframework.stereotype.Service)") == :yes
      assert m("@within(org.springframework.stereotype.Repository)") == :no
      assert m("bean(*Service)") == :yes
      assert m("bean(order*)") == :yes
      assert m("bean(*Repository)") == :no
      assert m("bean(*)", jp(%{bean: nil})) == :no
    end

    test "a bound parameter stands for its type" do
      bindings = %{"audited" => "com.shop.audit.Audited", "id" => "java.lang.String"}
      assert m("@annotation(audited)", jp(), %{bindings: bindings}) == :yes
      assert m("args(id, ..)", jp(), %{bindings: bindings}) == :yes
      assert m("@annotation(other)", jp(), %{bindings: bindings}) == :no

      assert m("@annotation(audited)", jp(), %{bindings: nil}) ==
               {:unresolved, "unknown type of the parameter audited"}
    end

    test "this and target ask for the class of the bean" do
      assert m("this(com.shop.order.OrderApi)") == :yes
      assert m("target(com.shop.order.OrderService)") == :yes
      assert m("@target(org.springframework.stereotype.Service)") == :yes
      assert m("target(java.util.List)") == :no
      assert m("!target(com.shop.order.OrderService)") == :no
      # Spring tests for an interface at run time, and ignores the `!`.
      assert m("!target(java.util.List)") == :no
      assert m("!target(com.other.Unknown)") == :maybe
    end

    test "args asks for what an argument may be" do
      assert m("args(String, int)") == :yes
      assert m("args(CharSequence, Integer)") == :yes
      assert m("args(Object, Object)") == :yes
      assert m("args(int)") == :no
      assert m("args(java.util.List, ..)") == :no

      object = jp(%{parameters: ["java.lang.Object"]})
      assert m("args(String)", object) == :maybe
      assert m("args(String[])", object) == :maybe
      assert m("!args(String)", object) == :maybe

      # No known type is both, so no argument is.
      api = jp(%{parameters: [@api]})
      assert m("args(com.shop.order.OrderService)", api) == :maybe
      assert m("args(java.util.List)", api) == :no
      assert m("args(#{@api})", jp(%{parameters: ["java.util.List"]})) == :no
      assert m("args(CharSequence)", jp(%{parameters: ["java.util.List"]})) == :maybe
    end

    test "@args asks for the annotations that an argument surely has" do
      valid = %{supertypes: ["a.Dto"], annotations: [%{"type" => "a.Valid"}], subtypes: []}
      dto = jp(%{parameters: ["a.Dto"], types: %{"a.Dto" => valid}})
      assert m("@args(a.Valid)", dto) == :yes
      assert m("@args(a.Other)", dto) == :no

      below = %{supertypes: ["a.Sub", "a.Dto"], annotations: [], subtypes: []}
      types = %{"a.Dto" => %{valid | subtypes: ["a.Sub"]}, "a.Sub" => below}
      assert m("@args(a.Valid)", %{dto | types: types}) == :maybe
      assert m("@args(a.Valid)", jp(%{parameters: ["java.util.List"]})) == :maybe
      assert m("@args(a.Valid, ..)") == :no
    end

    test "a nested class is within its outer class" do
      {:ok, p} = Pointcut.parse("within(a.Outer) && !within(a.*)")

      result =
        p
        |> Pointcut.prepare()
        |> Pointcut.on_class("a.Outer$Inner", nil, fn _ -> nil end)
        |> Pointcut.match(Pointcut.method(jp()))

      assert result == :no
      assert m("within(com.shop.order.OrderService$Item)") == :no
    end

    test "what cannot be decided is unresolved, possible if the rest limits it" do
      assert m("cflow(execution(* *(..)))") == {:unresolved, "cflow"}
      assert m("call(* *(..))") == {:unresolved, "call"}
      assert m("if()") == {:unresolved, "if"}
      assert m("within(com.other..*) && cflow(execution(* *(..)))") == :no
      assert m("within(com.shop..*) || cflow(execution(* *(..)))") == :yes
      assert m("!cflow(execution(* *(..)))") == {:unresolved, "cflow"}
      assert m("within(com.shop..*) && cflow(execution(* *(..)))") == {:maybe, "cflow"}
      assert m("within(*) && !bean(x) && missing()") == {:unresolved, "unknown pointcut missing"}

      {:ok, p} = Pointcut.parse("within(a.B) || !cflow(x()) && call(* *(..))")
      assert p |> Pointcut.prepare() |> Pointcut.unsupported() == ["call", "cflow"]
    end
  end

  describe "combinations" do
    test "&&, ||, ! and their word forms, with precedence" do
      assert m("within(com.shop..*) && !bean(*Service)") == :no
      assert m("within(com.shop..*) and not bean(*Repository)") == :yes
      assert m("bean(x) || bean(y) && within(com..*)") == :no
      assert m("bean(*Service) or bean(y) and within(nope..*)") == :yes
      assert m("(bean(*Service) || bean(y)) && within(nope..*)") == :no
      assert m("within(com.shop..*) && args(String, ..)") == :yes
    end

    test "named pointcuts resolve through the caller, with their own bindings" do
      {:ok, service} = Pointcut.parse("within(com.shop..*Service)")
      {:ok, audited} = Pointcut.parse("@annotation(a)")
      {:ok, loop} = Pointcut.parse("com.shop.Pointcuts.loop()")

      {:ok, inner} = Pointcut.parse("service()")

      resolve = fn
        nil, "com.shop.Pointcuts.service", 0 -> {:ok, service, %{}}
        nil, "audited", 1 -> {:ok, audited, %{bindings: %{"a" => "com.shop.audit.Audited"}}}
        nil, "com.shop.Pointcuts.loop", 0 -> {:ok, loop, %{}}
        nil, "inner", 0 -> {:ok, inner, %{scope: "com.shop.Pointcuts"}}
        "com.shop.Pointcuts", "service", 0 -> {:ok, service, %{}}
        _, _, _ -> :error
      end

      named = &m(&1, jp(), %{}, resolve)
      assert named.("com.shop.Pointcuts.service() && audited(x)") == :yes
      assert named.("com.shop.Pointcuts.service() && !audited(x)") == :no
      assert named.("inner()") == :yes
      assert named.("service()") == {:unresolved, "unknown pointcut service"}

      assert named.("com.shop.Pointcuts.loop()") ==
               {:unresolved, "cycle via com.shop.Pointcuts.loop"}
    end

    test "named pointcuts that use others twice end" do
      resolve = fn _, "p" <> n, 0 ->
        {:ok, p} =
          Pointcut.parse("p#{String.to_integer(n) + 1}() || p#{String.to_integer(n) + 1}()")

        {:ok, p, %{}}
      end

      assert {:unresolved, "named pointcuts nested" <> _} = m("p0()", jp(), %{}, resolve)
    end
  end

  describe "parse errors" do
    test "report what is wrong" do
      assert Pointcut.parse("") == {:error, "unexpected end of the expression"}
      assert Pointcut.parse("within(a..*") == {:error, "missing )"}
      assert Pointcut.parse("within") == {:error, "expected ( after within"}

      assert Pointcut.parse("within(a) bean(b)") ==
               {:error, "unexpected text after the expression"}

      assert Pointcut.parse("within(a) && ;") == {:error, "unexpected character \";\""}
      assert Pointcut.parse("within(a, b)") == {:error, "within takes one type"}
      assert {:error, "cannot read" <> _} = Pointcut.parse("execution(* place(..) x)")
      assert {:error, "missing parameters" <> _} = Pointcut.parse("execution(* place)")
      assert Pointcut.parse("a.*(x)") == {:error, "unknown designator a.*"}
    end

    test "limits length and depth" do
      long = "bean(" <> String.duplicate("x", 5000) <> ")"
      assert Pointcut.parse(long) == {:error, "longer than 4096 bytes"}

      deep = String.duplicate("(", 40) <> "bean(x)" <> String.duplicate(")", 40)
      assert Pointcut.parse(deep) == {:error, "nested deeper than 32 levels"}

      nots = String.duplicate("!", 40) <> "bean(x)"
      assert Pointcut.parse(nots) == {:error, "nested deeper than 32 levels"}

      assert Pointcut.parse(<<0xFF>>) == {:error, "not valid UTF-8"}
    end
  end

  ## Properties

  defp leaf do
    StreamData.one_of([
      StreamData.member_of([
        "within(com.shop..*)",
        "bean(*Service)",
        "@annotation(com.x.A)",
        "@annotation(com.x.A || !(com.x.B))",
        "within(@com.x.A(name = \"b\", level != 2) (com.shop..* && !com.shop.B)+)",
        "args(@com.x.A (*), (@com.x.B java.util.List<? extends Number>[]), int...)",
        "@args(com.x.A, ..)",
        "execution(@(com.x.A || com.x.B) !@com.x.C !static (void || String) (com.shop.A || B+).x*())",
        "execution(* com.shop..place(..) throws java.io.*, !com.x.E)",
        "execution(* !com.shop.B.x(java.util.Map<String, *>))",
        "args(String, ..)",
        "execution(public * com.shop..*Service.find*(String, ..))",
        "execution(* *(..))",
        "this(com.x.B+)",
        "cflow(x)",
        "service()",
        "com.shop.P.audited(a)"
      ])
    ])
    |> StreamData.map(fn text ->
      {:ok, p} = Pointcut.parse(text)
      p
    end)
  end

  defp tree do
    StreamData.tree(leaf(), fn child ->
      StreamData.one_of([
        StreamData.map(child, &{:not, &1}),
        StreamData.map({child, child}, fn {a, b} -> {:and, a, b} end),
        StreamData.map({child, child}, fn {a, b} -> {:or, a, b} end)
      ])
    end)
  end

  defp depth({:not, a}), do: 1 + depth(a)
  defp depth({op, a, b}) when op in [:and, :or], do: 1 + max(depth(a), depth(b))
  defp depth(_), do: 0

  property "print/1 writes what parse/1 reads back" do
    check all(p <- tree(), depth(p) < 16) do
      assert Pointcut.parse(Pointcut.print(p)) == {:ok, p}
    end
  end

  property "the order of super-types and annotations does not change a match" do
    check all(p <- tree(), depth(p) < 16, seed <- StreamData.integer()) do
      :rand.seed(:exsss, {seed, seed, seed})

      ordered =
        jp(%{annotations: [%{"type" => "com.shop.audit.Audited"}, %{"type" => "com.x.A"}]})

      type = types(%{})[@service]

      shuffled = %{
        ordered
        | annotations: Enum.shuffle(ordered.annotations),
          types: %{@service => %{type | supertypes: Enum.shuffle(type.supertypes)}}
      }

      assert match(p, shuffled) == match(p, ordered)
    end
  end

  # Pointcuts with the methods that Spring 7 ran each one for (Spring Boot
  # 4.2, all called once), and what is known about their types.
  test "selects what Spring selects" do
    fixture =
      "fixtures/spring-pointcuts.json"
      |> Path.expand(__DIR__)
      |> File.read!()
      |> :json.decode()

    types =
      Map.new(fixture["types"], fn {name, t} ->
        methods = t["methods"] && Enum.map(t["methods"], fn [name | types] -> {name, types} end)

        {name,
         %{
           supertypes: t["supertypes"],
           complete: t["complete"],
           subtypes: t["subtypes"],
           annotations: t["annotations"] || [],
           final: t["final"] == true,
           interface: t["interface"] == true,
           methods: methods
         }}
      end)

    methods =
      for {m, i} <- Enum.with_index(fixture["methods"]) do
        method = %{
          name: m["name"],
          parameters: m["parameters"] || [],
          returns: m["returns"],
          modifiers: m["modifiers"] || [],
          annotations: m["annotations"] || [],
          parameter_annotations: m["parameter_annotations"] || [],
          throws: m["throws"] || []
        }

        {i, m["class"], Pointcut.method(method)}
      end

    exact =
      for %{"pointcut" => text, "hits" => hits} = c <- fixture["cases"],
          {:ok, parsed} <- [Pointcut.parse(text)] do
        scope = %{bindings: c["bindings"] || %{}, package: "lab.pc.a"}
        prepared = Pointcut.prepare(parsed, scope)

        outcomes =
          for {i, class, m} <- methods do
            p = Pointcut.on_class(prepared, class, fixture["beans"][class], &types[&1])
            {i, Pointcut.match(p, m)}
          end

        sure = for {i, :yes} <- outcomes, do: i
        possible = for {i, :maybe} <- outcomes, do: i
        assert {text, sure -- hits} == {text, []}
        assert {text, hits -- (sure ++ possible)} == {text, []}
        Enum.sort(sure ++ possible) == hits
      end

    assert Enum.count(exact, & &1) == 254
  end
end
