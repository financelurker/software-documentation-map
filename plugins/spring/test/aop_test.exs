# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.AopTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

  @golden Path.expand("golden/aop-app.jsonl", __DIR__)
  @jar Path.expand("../../jar/test/fixtures/aop-app/aop-app.jar", __DIR__)
  @a "io.sdmap.aop."
  @logging @a <> "aspect.LoggingAspect"
  @audit @a <> "aspect.AuditAspect"
  @report @a <> "report."

  defp analyze(input, elements) do
    {:ok, c} = Analyzer.analyze(input)
    {c, Map.new(elements ++ c.elements, &{&1.id, label(&1)})}
  end

  defp analyze(elements \\ aop_app_elements()), do: analyze(aop_app(elements), elements)

  # The app with `properties` as its application.properties.
  defp with_properties(properties, elements \\ aop_app_elements()) do
    {:ok, entries} = :zip.unzip(File.read!(@jar), [:memory])
    entries = entries ++ [{~c"BOOT-INF/classes/application.properties", properties}]
    {:ok, {_, bytes}} = :zip.create(~c"aop-app.jar", entries, [:memory])
    analyze(%{input(bytes, elements) | links: aop_app().links}, elements)
  end

  # The intercepts links of the aop app, as {advice, target} => attributes.
  defp intercepts(c, n) do
    for l <- c.links, l.type == "intercepts", into: %{} do
      {{n[l.from], n[l.to]}, l.attributes}
    end
  end

  defp advice(c, n, prefix) do
    for {{from, to}, _} <- intercepts(c, n), String.starts_with?(from, prefix), do: to
  end

  defp codes(c, code), do: for(d <- c.diagnostics, d.code == code, do: d.message)

  test "an around advice over every service is one package link for its Spring beans" do
    {c, n} = analyze()

    assert %{
             {@logging <> "#time(Lorg/aspectj/lang/ProceedingJoinPoint;)Ljava/lang/Object;",
              @a <> "service"} => attributes
           } = intercepts(c, n)

    assert attributes == %{
             "phase" => "around",
             "mechanism" => "proxy",
             "binding" => "pattern",
             "stage" => "invocation",
             "pattern" => "execution(* io.sdmap.aop.service..*(..))",
             "order" => 1,
             "scope" => %{
               "represented_by" => %{"framework" => "spring"},
               "methods" => %{
                 "access_none" => ~w(abstract final private static),
                 "initializers" => false
               }
             }
           }

    # Read back, the link stands for the methods the proxy reaches in the
    # two service beans: not the private, final or static ones, not the
    # constructors, not MoneyUtil, which is no bean.
    [link] = for l <- c.links, n[l.to] == @a <> "service", do: l
    represents = for l <- c.links, l.type == "represents", do: l
    by_id = Map.new(aop_app_elements() ++ c.elements, &{&1.id, &1})
    index = Index.new(by_id, [link | represents])

    assert link |> then(&Index.places(index, &1)) |> Enum.map(&n[&1]) |> Enum.sort() == [
             @a <> "service.OrderService#find(Ljava/lang/String;)Ljava/lang/String;",
             @a <> "service.OrderService#place(Ljava/lang/String;I)Ljava/lang/String;",
             @a <> "service.PaymentService#pay(Ljava/lang/String;)V"
           ]
  end

  test "named pointcuts with an annotation binding link the annotated method only" do
    {c, n} = analyze()

    assert advice(c, n, @audit <> "#") |> Enum.filter(&String.contains?(&1, "service")) ==
             [@a <> "service.OrderService#place(Ljava/lang/String;I)Ljava/lang/String;"]

    assert %{"phase" => "after_returning", "order" => 2, "pattern" => pattern} =
             intercepts(c, n)[
               {@audit <> "#audit(Lio/sdmap/aop/audit/Audited;Ljava/lang/Object;)V",
                @a <> "service.OrderService#place(Ljava/lang/String;I)Ljava/lang/String;"}
             ]

    assert pattern ==
             "io.sdmap.aop.aspect.Pointcuts.service() && io.sdmap.aop.aspect.Pointcuts.audited(audited)"
  end

  test "bean() with a negated execution leaves out the excluded methods" do
    {c, n} = analyze()
    targets = advice(c, n, @audit <> "#check")
    assert targets == [@a <> "repo.OrderRepository#save(Ljava/lang/String;)V"]
  end

  test "args() with a binding is a link to the methods whose parameter has the type" do
    {c, n} = analyze()

    assert [{_, attributes}] =
             for(
               {{from, _to}, a} <- intercepts(c, n),
               String.contains?(from, "#failed"),
               do: {from, a}
             )

    refute Map.has_key?(attributes, "heuristic")
    assert attributes["phase"] == "after_throwing"

    assert advice(c, n, @audit <> "#failed") ==
             [@a <> "web.OrderController#get(Ljava/lang/String;)Ljava/lang/String;"]
  end

  test "cflow() links nothing and warns, and a class that is no bean is not advised" do
    {c, n} = analyze()
    assert advice(c, n, @audit <> "#deep") == []
    assert advice(c, n, @audit <> "#money") == []
    assert [message] = for(m <- codes(c, :unresolved_pointcut), m =~ "AuditAspect", do: m)
    assert message =~ "(cflow); Spring never runs such advice"
  end

  describe "a method that beans inherit" do
    # Both services extend Base, which declares close(). The targets there
    # of the logging advice with this pointcut, as {method, classes named}.
    defp inherited(pointcut, change \\ & &1) do
      elements = aop_app_elements() |> Enum.map(&heir(&1, pointcut)) |> Enum.concat(base())
      {c, n} = elements |> Enum.map(change) |> analyze()

      for {{@logging <> "#time" <> _, @a <> "service.Base" <> to}, a} <- intercepts(c, n) do
        names = for key <- a["scope"]["objects"] || [], do: String.replace_prefix(key, @a, "")
        {to, names}
      end
    end

    defp heir(%{type: "unit", key: @a <> "service." <> name} = e, _pointcut)
         when name in ~w(OrderService PaymentService),
         do: put_in(e.attributes["super"], @a <> "service.Base")

    defp heir(%{type: "function", key: @logging <> "#time" <> _} = e, pointcut) do
      [around] = e.attributes["annotations"]
      put_in(e.attributes["annotations"], [put_in(around["values"]["value"], pointcut)])
    end

    defp heir(e, _pointcut), do: e

    defp base do
      service = Enum.find(aop_app_elements(), &(&1.key == @a <> "service.OrderService"))
      attributes = %{service.attributes | "annotations" => [], "access" => ["abstract", "public"]}

      base =
        Element.new("unit", service.source, @a <> "service.Base",
          name: "Base",
          parent: service.parent,
          attributes: attributes
        )

      close =
        Element.new("function", service.source, base.key <> "#close()V",
          name: "close()",
          parent: base.id,
          attributes: %{
            "access" => ["public"],
            "annotations" => [],
            "descriptor" => "()V",
            "kind" => "method",
            "parameters" => [],
            "returns" => "void"
          }
        )

      [base, close]
    end

    test "is linked where the pointcut selects its class or the object" do
      close = "#close()V"
      assert inherited("within(io.sdmap.aop.service..*)") == [{close, []}]
      assert inherited("execution(* io.sdmap.aop.service.Base.*(..))") == [{close, []}]
      assert inherited("target(io.sdmap.aop.service.Base)") == [{close, []}]

      only = [{close, ["service.OrderService"]}]
      assert inherited("bean(orderService)") == only
      assert inherited("target(io.sdmap.aop.service.OrderService)") == only
    end

    test "is linked in a class of another source" do
      core = Element.new("artifact", "core", "core", name: "core")
      id = &SdmapSpec.Id.element_id(&1, "core", &2)
      [base, close] = for e <- base(), do: %{e | source: "core", id: id.(e.type, e.key)}
      pointcut = "within(io.sdmap.aop.service..*)"
      app = Enum.map(aop_app_elements(), &heir(&1, pointcut))
      elements = [core, %{base | parent: core.id}, %{close | parent: base.id} | app]

      input = aop_app(elements)
      sources = input.sources ++ [%{hd(input.sources) | id: "core"}]
      read = fn _source, "artifact" -> input.read.(hd(sources).id, "artifact") end
      {c, n} = analyze(%{input | sources: sources, read: read}, elements)

      assert (@a <> "service.Base#close()V") in advice(c, n, @logging <> "#time")
    end

    test "is not linked where the pointcut names a class that only inherits it" do
      assert inherited("within(io.sdmap.aop.service.OrderService)") == []
      assert inherited("execution(* io.sdmap.aop.service.OrderService.*(..))") == []
    end

    test "is not linked if a bean overrides it" do
      own = fn
        %{key: @a <> "service.OrderService#place" <> _} = e ->
          a = Map.merge(e.attributes, %{"parameters" => [], "descriptor" => "()V"})
          %{e | key: @a <> "service.OrderService#close()V", attributes: a}

        e ->
          e
      end

      assert inherited("bean(orderService)", own) == []
      assert inherited("bean(paymentService)", own) == [{"#close()V", []}]
    end
  end

  describe "an imported aspect that extends an abstract one" do
    # The targets of an advice method in the report package, with whether
    # the link is heuristic.
    defp report(advice) do
      {c, n} = analyze()

      for {{from, to}, a} <- intercepts(c, n), String.starts_with?(from, @report <> advice) do
        {String.replace_prefix(to, @report, ""), a["heuristic"] == true}
      end
      |> Enum.sort()
    end

    test "has the advice it inherits, with its own pointcut" do
      assert report("EntryAspect#enter") == [
               {"ReportService#export(Ljava/lang/Object;)V", false},
               {"ReportService$Part", false}
             ]
    end

    test "links as possible what an argument, a bean name or a library decides" do
      assert report("ReportAspect#text") == [
               {"ReportService#export(Ljava/lang/Object;)V", true},
               {"ReportService$Part", false}
             ]

      assert report("ReportAspect#library") == [
               {"ReportService#export(Ljava/lang/Object;)V", true},
               {"ReportService#titles()Ljava/util/List;", true},
               {"ReportService$Part", true}
             ]

      assert report("ReportAspect#named") == [
               {"ReportService#export(Ljava/lang/Object;)V", true},
               {"ReportService#titles()Ljava/util/List;", false}
             ]

      {c, _} = analyze()
      assert [message] = for(m <- codes(c, :unresolved_pointcut), m =~ "ReportAspect", do: m)
      assert message =~ "unknown pointcut com.library.Pointcuts.known"
      assert message =~ "linked as possible"
    end

    test "asks for declared exceptions and the name of a nested bean" do
      assert report("ReportAspect#risky") == [
               {"ReportService#export(Ljava/lang/Object;)V", false}
             ]

      assert report("ReportAspect#part") == [{"ReportService$Part", false}]
    end
  end

  test "advice says whether it goes on to the method, and runs only for what the method returns" do
    {c, n} = analyze()
    archive = @a <> "archive.ArchiveAspect#"

    links =
      for {{from, to}, a} <- intercepts(c, n), String.starts_with?(from, archive), into: %{} do
        [name | _] = from |> String.replace_prefix(archive, "") |> String.split("(")
        [_, method] = String.split(to, "ArchiveService#")
        {{name, method |> String.split("(") |> hd()}, a["proceeds"]}
      end

    assert links == %{
             {"timed", "store"} => nil,
             {"cached", "find"} => "possible",
             {"skipped", "drop"} => "never",
             {"refused", "close"} => "never",
             # Not drop, which returns nothing, nor close, which always throws.
             {"returned", "store"} => nil,
             {"returned", "find"} => nil
           }

    # Where they do so: also in the body of a lambda.
    proceeds =
      for %{attributes: %{"steps" => steps}} = e <- c.enrichments,
          key = n[e.element],
          String.starts_with?(key, archive),
          %{"kind" => "proceed", "layer" => "spring", "nodes" => [_]} <- steps,
          do: key |> String.replace_prefix(archive, "") |> String.split("(") |> hd()

    assert Enum.sort(proceeds) == ["cached", "lambda$timed$0", "timed"]
  end

  test "advisor beans and XML <aop:config> warn that they are not read yet" do
    {c, _n} = analyze()
    messages = codes(c, :aspect_not_supported)
    assert Enum.any?(messages, &(&1 =~ "legacy-aop.xml"))
    assert Enum.any?(messages, &(&1 =~ "AdvisorConfig" and &1 =~ "DefaultPointcutAdvisor"))
  end

  test "without aspectjweaver, Spring Boot does not switch AOP on" do
    elements =
      Enum.reject(
        aop_app_elements(),
        &(&1.type == "library" and &1.attributes["artifact"] == "aspectjweaver")
      )

    {c, n} = analyze(elements)
    assert intercepts(c, n) == %{}
    assert length(codes(c, :aspect_not_enabled)) == 5
  end

  test "spring.aop.auto=false switches AOP off" do
    {c, n} = with_properties("spring.aop.auto=false\n")
    assert intercepts(c, n) == %{}
    assert length(codes(c, :aspect_not_enabled)) == 5
  end

  describe "an aspect in a module, without a switch of its own," do
    # The app without aspectjweaver, and the Spring Boot application that
    # bundles the app's libraries and what `bundles` makes of its artifact.
    defp as_module(bundles, properties \\ "") do
      {libraries, others} = Enum.split_with(aop_app_elements(), &(&1.type == "library"))
      weaver? = &(&1.attributes["artifact"] == "aspectjweaver")
      artifact = Enum.find(others, &(&1.type == "artifact"))
      module = aop_app(others ++ Enum.reject(libraries, weaver?))
      input = in_application(module, bundles.(artifact) ++ libraries, properties)
      analyze(input, input.elements)
    end

    test "is switched on by the application that bundles the module" do
      {c, n} = as_module(&[&1])
      {alone, names} = analyze()

      assert intercepts(c, n) == intercepts(alone, names)
      assert codes(c, :aspect_not_enabled) == []
    end

    test "stays off if the application does not bundle the module, or switches AOP off" do
      for {c, n} <- [as_module(fn _ -> [] end), as_module(&[&1], "spring.aop.auto=false\n")] do
        assert intercepts(c, n) == %{}
        assert length(codes(c, :aspect_not_enabled)) == 5
      end
    end
  end

  test "a JDK proxy reaches only the methods an interface declares" do
    elements =
      for e <- aop_app_elements() do
        if e.key == @a <> "repo.OrderRepository",
          do: put_in(e.attributes["interfaces"], ["java.lang.Runnable"]),
          else: e
      end

    {c, n} = with_properties("spring.aop.proxy-target-class=false\n", elements)
    assert advice(c, n, @audit <> "#check") == []
    assert advice(c, n, @logging <> "#") == [@a <> "service"]
  end

  test "matches the golden file" do
    {c, _n} = analyze()
    actual = canonical(c)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "the order of the elements does not change the result" do
    elements = aop_app_elements()
    expected = canonical(elem(analyze(elements), 0))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(elem(analyze(shuffled), 0)) == expected
    end
  end

  # The AOP links and warnings, one JSON value per line.
  defp canonical(c) do
    links =
      c.links
      |> Enum.filter(&(&1.type == "intercepts"))
      |> Enum.sort_by(&Link.sort_key/1)
      |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          d.code in [:aspect_not_enabled, :aspect_not_supported, :unresolved_pointcut],
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    (links ++ diagnostics) |> Enum.map_join(&(CanonicalJson.encode!(&1) <> "\n"))
  end
end
