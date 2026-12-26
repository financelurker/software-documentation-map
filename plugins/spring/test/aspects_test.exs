# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.AspectsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

  @golden Path.expand("golden/aspects-app.jsonl", __DIR__)
  @a "io.sdmap.aspects."
  @tx "aspect spring transaction"
  @enable "org.springframework.transaction.annotation.EnableTransactionManagement"

  defp analyze(elements \\ aspects_app_elements()) do
    {:ok, c} = Analyzer.analyze(aspects_app(elements))
    names = Map.new(elements ++ c.elements, &{&1.id, label(&1)})
    {c, names}
  end

  # The intercepts links of an interceptor, by the label of their target.
  defp intercepts(c, n, interceptor \\ @tx) do
    for l <- c.links, l.type == "intercepts", n[l.from] == interceptor, into: %{} do
      {n[l.to], l.attributes}
    end
  end

  # What a link to a class stands for: the methods a Spring 6 proxy reaches.
  @class_scope %{
    "scope" => %{
      "methods" => %{"access_none" => ~w(abstract final private static), "initializers" => false}
    }
  }

  defp proxy(settings, extra \\ %{}) do
    %{
      "phase" => "around",
      "mechanism" => "proxy",
      "binding" => "annotation",
      "stage" => "invocation"
    }
    |> Map.merge(extra)
    |> then(&if(settings == %{}, do: &1, else: Map.put(&1, "transaction", settings)))
  end

  # Elements without the switch of the configuration class.
  defp without_switch(elements) do
    Enum.map(elements, fn
      %Element{key: @a <> "TxConfig"} = e ->
        annotations = Enum.reject(e.attributes["annotations"], &(&1["type"] == @enable))
        %{e | attributes: Map.put(e.attributes, "annotations", annotations)}

      e ->
        e
    end)
  end

  # The warnings aspect_not_enabled as {class, annotation}, sorted.
  defp warnings(c, n) do
    for d <- c.diagnostics, d.code == :aspect_not_enabled do
      [_, label] = Regex.run(~r/\A[^:]+: (.+?) has no effect/, d.message)
      {n[d.location["element"]], label}
    end
    |> Enum.sort()
  end

  # Changes the annotations of a class (by its simple name).
  defp annotate(elements, class, fun) do
    key = @a <> class

    Enum.map(elements, fn
      %Element{key: ^key} = e ->
        %{e | attributes: Map.update(e.attributes, "annotations", [], fun)}

      e ->
        e
    end)
  end

  defp without_spring_tx(elements),
    do:
      Enum.reject(elements, &(&1.type == "library" and &1.attributes["artifact"] == "spring-tx"))

  test "links the transaction interceptor to each place a transaction runs round" do
    {c, n} = analyze()
    ordered = %{"order" => 100}

    assert intercepts(c, n) == %{
             # Every method of the class alike: the class.
             (@a <> "AccountService") => proxy(%{}, Map.merge(ordered, @class_scope)),
             # A class default and a method of its own: each method that a
             # proxy reaches, none of the final, static and private ones.
             (@a <> "OrderService#find(J)Ljava/util/Optional;") =>
               proxy(%{"read_only" => true}, ordered),
             (@a <> "OrderService#place(Lio/sdmap/aspects/Order;)Lio/sdmap/aspects/Order;") =>
               proxy(
                 %{
                   "propagation" => "requires_new",
                   "isolation" => "serializable",
                   "timeout" => 5,
                   "rollback_for" => ["java.lang.IllegalStateException"],
                   "manager" => "ordersTx"
                 },
                 ordered
               ),
             # Through the method of its interface.
             (@a <> "ReportService#report()Ljava/lang/String;") =>
               proxy(%{"timeout" => 30}, ordered),
             # A composed annotation, and the Jakarta annotation.
             (@a <> "CatalogService#browse()Ljava/lang/String;") =>
               proxy(%{"read_only" => true}, ordered),
             (@a <> "CatalogService#restock()V") =>
               proxy(
                 %{
                   "propagation" => "mandatory",
                   "rollback_for" => ["java.lang.IllegalArgumentException"]
                 },
                 ordered
               ),
             # Spring Data's own transactions, without order.
             (@a <> "OrderRepository#save(Ljava/lang/Object;)Ljava/lang/Object;") =>
               proxy(%{"implicit" => true}),
             (@a <> "OrderRepository#findById(Ljava/lang/Object;)Ljava/util/Optional;") =>
               proxy(%{"implicit" => true, "read_only" => true}),
             # A method it declares: only through its own annotation.
             (@a <> "OrderRepository#countByIdGreaterThan(J)J") => proxy(%{"timeout" => 10})
           }

    assert warnings(c, n) == [{@a <> "AdminService", "@RolesAllowed"}]
  end

  test "an inherited method goes by the class that declares it, for @Async by the bean" do
    # MailService inherits the methods of PlainBase, as CatalogService does.
    target = fn annotated, annotation, interceptor ->
      elements =
        aspects_app_elements()
        |> Enum.map(fn
          %Element{type: "unit", key: @a <> name} = e
          when name in ~w(MailService CatalogService) ->
            put_in(e.attributes["super"], @a <> "PlainBase")

          e ->
            e
        end)
        |> Enum.concat(plain_base())
        |> annotate(annotated, &[%{"type" => annotation, "values" => %{}} | &1])

      {c, n} = analyze(elements)

      for {@a <> "PlainBase" <> to, a} <- intercepts(c, n, interceptor),
          do: {to, a["scope"]["objects"]}
    end

    tx = "org.springframework.transaction.annotation.Transactional"
    async = "org.springframework.scheduling.annotation.Async"
    assert target.("MailService", tx, @tx) == []
    # On the class itself, the link stands for all its methods.
    assert target.("PlainBase", tx, @tx) == [{"", nil}]

    assert target.("MailService", async, "aspect spring async") == [
             {"#ping()V", [@a <> "MailService"]}
           ]

    assert target.("PlainBase", async, "aspect spring async") == [{"", nil}]
  end

  test "a method that a bean inherits from a class of another source" do
    async = %{"type" => "org.springframework.scheduling.annotation.Async", "values" => %{}}
    id = &SdmapSpec.Id.element_id(&1, "core", &2)

    app =
      Enum.map(aspects_app_elements(), &heir/1) |> annotate("MailService", &[async | &1])

    core = Element.new("artifact", "core", "core", name: "core")
    [class, method] = for e <- plain_base(), do: %{e | source: "core", id: id.(e.type, e.key)}
    elements = [core, %{class | parent: core.id}, %{method | parent: class.id} | app]

    input = aspects_app(elements)
    sources = input.sources ++ [%{hd(input.sources) | id: "core"}]
    read = fn _source, "artifact" -> input.read.(hd(sources).id, "artifact") end
    {:ok, c} = Analyzer.analyze(%{input | sources: sources, read: read})
    n = Map.new(elements ++ c.elements, &{&1.id, label(&1)})

    assert %{(@a <> "PlainBase#ping()V") => link} = intercepts(c, n, "aspect spring async")
    refute is_map_key(link, "scope")
  end

  defp heir(%Element{type: "unit", key: @a <> "MailService"} = e),
    do: put_in(e.attributes["super"], @a <> "PlainBase")

  defp heir(e), do: e

  # A class with a method, without annotations.
  defp plain_base do
    like = &Enum.find(aspects_app_elements(), fn e -> e.type == &1 and e.key == @a <> &2 end)
    class = like.("unit", "MailService")
    method = like.("function", "MailService#sendNow(Ljava/lang/String;)V")
    attributes = Map.put(class.attributes, "annotations", [])

    base =
      Element.new("unit", class.source, @a <> "PlainBase",
        name: "PlainBase",
        parent: class.parent,
        attributes: attributes
      )

    ping =
      Element.new("function", class.source, base.key <> "#ping()V",
        name: "ping()",
        parent: base.id,
        attributes: Map.merge(method.attributes, %{"descriptor" => "()V", "parameters" => []})
      )

    [base, ping]
  end

  test "creates the interceptor in the group aspects of the artifact" do
    {c, _n} = analyze()
    tx = Enum.find(c.elements, &(&1.key == @tx))
    group = Enum.find(c.elements, &(&1.key == "aspects"))

    assert tx.type == "component" and tx.parent == group.id
    assert tx.layers == ["aspects"]
    assert tx.attributes["aspect"] == %{"concerns" => ["transaction"], "mechanism" => "proxy"}
  end

  test "Spring Boot with spring-tx switches transactions on without the annotation" do
    {c, n} = analyze(without_switch(aspects_app_elements()))
    links = intercepts(c, n)

    assert links[@a <> "AccountService"] == proxy(%{}, @class_scope)
    assert map_size(links) == 9
  end

  test "warns of annotations that nothing switches on, and links nothing" do
    {c, n} = analyze(aspects_app_elements() |> without_switch() |> without_spring_tx())

    assert intercepts(c, n) == %{}
    refute Enum.any?(c.elements, &(&1.key == @tx))

    assert c
           |> warnings(n)
           |> Enum.filter(fn {_class, label} -> label == "@Transactional" end)
           |> Enum.map(&elem(&1, 0)) ==
             Enum.map(~w(AccountService CatalogService OrderService ReportService), &(@a <> &1))
  end

  test "the application that bundles a module switches its transactions on" do
    {libraries, others} =
      Enum.split_with(without_switch(aspects_app_elements()), &(&1.type == "library"))

    artifact = Enum.find(others, &(&1.type == "artifact"))
    module = aspects_app(others ++ without_spring_tx(libraries))
    input = in_application(module, [artifact | libraries])
    {:ok, c} = Analyzer.analyze(input)
    names = Map.new(input.elements ++ c.elements, &{&1.id, label(&1)})
    {alone, n} = analyze(others ++ libraries)

    assert intercepts(c, names) == intercepts(alone, n)
    assert map_size(intercepts(c, names)) == 9
    assert warnings(c, names) |> Enum.filter(&(elem(&1, 1) == "@Transactional")) == []
  end

  test "a switch on a configuration class with a profile makes the links heuristic" do
    elements =
      Enum.map(aspects_app_elements(), fn
        %Element{key: @a <> "TxConfig"} = e ->
          profile = %{
            "type" => "org.springframework.context.annotation.Profile",
            "values" => %{"value" => ["tx"]}
          }

          %{e | attributes: Map.update!(e.attributes, "annotations", &(&1 ++ [profile]))}

        e ->
          e
      end)

    {c, n} = analyze(elements)
    links = intercepts(c, n)
    assert links[@a <> "AccountService"]["heuristic"] == true
  end

  test "mode ASPECTJ weaves public methods, final ones too, but not private ones" do
    elements =
      Enum.map(aspects_app_elements(), fn
        %Element{key: @a <> "TxConfig"} = e ->
          annotations =
            Enum.map(e.attributes["annotations"], fn
              %{"type" => @enable} = a ->
                put_in(a, ["values", "mode"], %{
                  "enum" => "org.springframework.context.annotation.AdviceMode",
                  "constant" => "ASPECTJ"
                })

              a ->
                a
            end)

          %{e | attributes: Map.put(e.attributes, "annotations", annotations)}

        e ->
          e
      end)

    {c, n} = analyze(elements)
    links = intercepts(c, n)
    assert links[@a <> "OrderService#archive()V"]["mechanism"] == "weaving"
    refute Map.has_key?(links, @a <> "OrderService#check(Lio/sdmap/aspects/Order;)V")
    refute Map.has_key?(links, @a <> "OrderService#none()Lio/sdmap/aspects/OrderService;")
  end

  defp at(attributes, extra \\ %{}),
    do:
      Map.merge(
        %{"binding" => "annotation", "mechanism" => "proxy", "stage" => "invocation"},
        Map.merge(attributes, extra)
      )

  test "links the interceptors of the other concerns" do
    {c, n} = analyze()

    assert intercepts(c, n, "aspect spring async") == %{
             (@a <> "MailService#send(Ljava/lang/String;)V") =>
               at(%{"phase" => "around", "async" => %{"executor" => "mailExecutor"}})
           }

    cached = %{"phase" => "around", "order" => 50}

    assert intercepts(c, n, "aspect spring caching") == %{
             # The cache of @CacheConfig, and the expressions as text.
             (@a <> "PriceService#price(J)Ljava/lang/String;") =>
               at(cached, %{
                 "caching" => %{
                   "operation" => ["cacheable"],
                   "cache" => ["prices"],
                   "key" => "#id",
                   "unless" => "#result == null"
                 }
               }),
             (@a <> "PriceService#clear()V") =>
               at(cached, %{
                 "caching" => %{
                   "operation" => ["evict"],
                   "cache" => ["prices"],
                   "all_entries" => true
                 }
               }),
             # @Caching: its operations together.
             (@a <> "PriceService#update(J)Ljava/lang/String;") =>
               at(cached, %{
                 "caching" => %{"operation" => ["evict", "put"], "cache" => ["offers", "prices"]}
               })
           }

    assert intercepts(c, n, "aspect spring retry") == %{
             # Spring Retry, with the class's @Recover method.
             (@a <> "StockClient#stock(J)I") =>
               at(%{
                 "phase" => "around",
                 "retry" => %{
                   "max_attempts" => 5,
                   "retry_for" => ["java.io.IOException"],
                   "recover" => ["noStock"]
                 }
               }),
             # Spring 7's own.
             (@a <> "StockClient#reserve(J)I") =>
               at(%{
                 "phase" => "around",
                 "retry" => %{"max_retries" => 2, "retry_for" => ["java.io.IOException"]}
               })
           }

    assert intercepts(c, n, "aspect spring rate_limit") == %{
             (@a <> "StockClient#reserve(J)I") =>
               at(%{"phase" => "around", "rate_limit" => %{"limit" => 4}})
           }

    # The class's @Secured holds for every method, besides a method's own
    # pre/post annotation; @RolesAllowed is not switched on.
    secured = %{"secured" => ["ROLE_USER"]}

    assert intercepts(c, n, "aspect spring security") == %{
             (@a <> "AdminService#overview()Ljava/lang/String;") =>
               at(%{"phase" => "before", "security" => secured}),
             (@a <> "AdminService#audit()Ljava/lang/String;") =>
               at(%{"phase" => "before", "security" => secured}),
             (@a <> "AdminService#purge()V") =>
               at(%{
                 "phase" => "before",
                 "order" => 200,
                 "security" => Map.put(secured, "pre_authorize", "hasRole('ADMIN')")
               }),
             (@a <> "AdminService#owner(J)Ljava/lang/String;") =>
               at(%{
                 "phase" => "around",
                 "order" => 500,
                 "security" =>
                   Map.put(secured, "post_authorize", "returnObject == authentication.name")
               })
           }

    # Only the method with a constraint; Spring Boot with Hibernate
    # Validator switches it on.
    assert intercepts(c, n, "aspect spring validation") == %{
             (@a <> "SignupService#register(Ljava/lang/String;)V") =>
               at(%{"phase" => "before", "validation" => %{"parameters" => true}})
           }
  end

  test "creates one interceptor per concern in use" do
    {c, _n} = analyze()

    assert c.elements
           |> Enum.filter(&String.starts_with?(&1.key, "aspect spring "))
           |> Enum.map(&{&1.key, &1.attributes["aspect"]})
           |> Enum.sort() ==
             Enum.map(
               ~w(async caching rate_limit retry security transaction validation),
               &{"aspect spring " <> &1, %{"concerns" => [&1], "mechanism" => "proxy"}}
             )
  end

  test "without their switches, the annotations warn and link nothing" do
    elements =
      annotate(aspects_app_elements(), "FeaturesConfig", fn annotations ->
        Enum.filter(
          annotations,
          &(&1["type"] == "org.springframework.context.annotation.Configuration")
        )
      end)

    {c, n} = analyze(elements)

    for concern <- ~w(async caching retry rate_limit security),
        do: assert(intercepts(c, n, "aspect spring " <> concern) == %{})

    assert map_size(intercepts(c, n, "aspect spring validation")) == 1

    assert warnings(c, n) == [
             {@a <> "AdminService", "@PostAuthorize"},
             {@a <> "AdminService", "@PreAuthorize"},
             {@a <> "AdminService", "@RolesAllowed"},
             {@a <> "AdminService", "@Secured"},
             {@a <> "MailService", "@Async"},
             {@a <> "PriceService", "caching annotations"},
             {@a <> "StockClient", "@ConcurrencyLimit"},
             {@a <> "StockClient", "@Retryable"},
             {@a <> "StockClient", "@Retryable"}
           ]
  end

  describe "a bean method that a security rule calls" do
    @purge @a <> "AdminService#purge()V"
    @owner @a <> "AdminService#owner(J)Ljava/lang/String;"
    @audit @a <> "AdminService#audit()Ljava/lang/String;"

    # `purge` with the rule, and `owner` with the rule `post`.
    defp with_rules(pre, post \\ "true") do
      Enum.map(aspects_app_elements(), fn e ->
        case e.key do
          @purge -> with_rule(e, pre)
          @owner -> with_rule(e, post)
          _ -> e
        end
      end)
    end

    defp with_rule(method, rule) do
      update_in(method.attributes["annotations"], fn annotations ->
        Enum.map(annotations, &put_in(&1, ["values", "value"], rule))
      end)
    end

    defp rule_calls(elements) do
      {c, n} = analyze(elements)

      links =
        for l <- c.links,
            l.type == "intercepts",
            String.starts_with?(n[l.to], @a <> "AdminService"),
            not String.starts_with?(n[l.from], "aspect "),
            into: %{},
            do: {{n[l.from], n[l.to]}, l.attributes}

      {links, for(d <- c.diagnostics, d.code == :rule_bean_not_found, do: d.message)}
    end

    test "runs where the rule does, inside it" do
      assert {links, []} =
               rule_calls(with_rules("@adminService.audit() and true", "!@adminService.audit()"))

      assert links == %{
               {@audit, @purge} => at(%{"phase" => "before", "order" => 201}),
               {@audit, @owner} => at(%{"phase" => "after_returning", "order" => 501})
             }
    end

    test "is found in a repository, and by its number of arguments" do
      assert {links, []} = rule_calls(with_rules("@orderRepository.findById(#id).present"))
      assert [{from, @purge}] = Map.keys(links)
      assert from =~ "OrderRepository#findById("

      assert {none, [message]} = rule_calls(with_rules("@adminService.audit(#id)"))
      assert none == %{}
      assert message =~ "@adminService.audit"
    end

    test "is found by the name that the stereotype gives the bean" do
      elements =
        "@admin.audit()"
        |> with_rules()
        |> annotate("AdminService", fn annotations ->
          Enum.map(annotations, fn a ->
            if String.ends_with?(a["type"], ".Service"),
              do: put_in(a, ["values", "value"], "admin"),
              else: a
          end)
        end)

      assert {%{{@audit, @purge} => _}, []} = rule_calls(elements)
    end

    test "is not guessed: an unknown bean warns, a string or a broken rule names none" do
      assert {none, [message]} = rule_calls(with_rules("@guard.mayRead(#id)"))
      assert none == %{}
      assert message =~ "purge()V: the security rule calls @guard.mayRead"

      assert rule_calls(with_rules("'@adminService.audit()' == #x", "@adminService.audit(")) ==
               {%{}, []}
    end

    test "follows the order that the switch names" do
      elements =
        "@adminService.audit()"
        |> with_rules()
        |> annotate("FeaturesConfig", fn annotations ->
          Enum.map(annotations, fn a ->
            if String.ends_with?(a["type"], ".EnableMethodSecurity"),
              do: put_in(a, ["values", "order"], 7),
              else: a
          end)
        end)

      assert {links, []} = rule_calls(elements)
      assert links[{@audit, @purge}]["order"] == 8
    end
  end

  test "jsr250Enabled switches @RolesAllowed on, besides the class's @Secured" do
    elements =
      annotate(aspects_app_elements(), "FeaturesConfig", fn annotations ->
        Enum.map(annotations, fn a ->
          if String.ends_with?(a["type"], ".EnableMethodSecurity"),
            do: put_in(a, ["values", "jsr250Enabled"], true),
            else: a
        end)
      end)

    {c, n} = analyze(elements)

    assert intercepts(c, n, "aspect spring security")[
             @a <> "AdminService#audit()Ljava/lang/String;"
           ] ==
             at(%{
               "phase" => "before",
               "security" => %{"secured" => ["ROLE_USER"], "roles_allowed" => ["AUDITOR"]}
             })

    assert warnings(c, n) == []
  end

  test "method validation needs a Bean Validation provider or its post processor" do
    without =
      Enum.reject(
        aspects_app_elements(),
        &(&1.type == "library" and &1.attributes["artifact"] == "hibernate-validator")
      )

    {c, n} = analyze(without)
    assert intercepts(c, n, "aspect spring validation") == %{}

    assert warnings(c, n) -- [{@a <> "AdminService", "@RolesAllowed"}] == [
             {@a <> "SignupService", "@Validated"}
           ]

    # A @Bean method that returns Spring's MethodValidationPostProcessor.
    with_bean =
      Enum.map(without, fn
        %Element{key: @a <> "MailService#sendNow(Ljava/lang/String;)V"} = m ->
          attributes =
            m.attributes
            |> Map.put("annotations", [
              %{"type" => "org.springframework.context.annotation.Bean", "values" => %{}}
            ])
            |> Map.put(
              "returns",
              "org.springframework.validation.beanvalidation.MethodValidationPostProcessor"
            )

          %{m | attributes: attributes}

        e ->
          e
      end)

    {c, n} = analyze(with_bean)
    assert map_size(intercepts(c, n, "aspect spring validation")) == 1
  end

  test "a JDK proxy reaches interface methods only, unless a switch asks for class proxies" do
    # A plain Spring application, whose AccountService has an interface
    # that declares none of its methods.
    elements =
      aspects_app_elements()
      |> Enum.map(fn
        %Element{type: "artifact"} = e ->
          %{e | attributes: Map.delete(e.attributes, "layout")}

        %Element{key: @a <> "AccountService"} = e ->
          put_in(e.attributes["interfaces"], [@a <> "ReportApi"])

        e ->
          e
      end)
      |> annotate("AspectsApplication", fn _ -> [] end)

    {c, n} = analyze(elements)
    links = intercepts(c, n)
    refute Map.has_key?(links, @a <> "AccountService")
    # A class without an interface gets a class proxy all the same.
    assert Map.has_key?(links, @a <> "CatalogService#browse()Ljava/lang/String;")

    # proxyTargetClass on any switch of Spring's shared auto-proxy creator.
    class_proxies =
      annotate(elements, "FeaturesConfig", fn annotations ->
        Enum.map(annotations, fn a ->
          if a["type"] == "org.springframework.cache.annotation.EnableCaching",
            do: put_in(a, ["values", "proxyTargetClass"], true),
            else: a
        end)
      end)

    {c, n} = analyze(class_proxies)
    assert Map.has_key?(intercepts(c, n), @a <> "AccountService")
  end

  test "matches the golden file" do
    {c, _n} = analyze()
    actual = canonical(c)
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "the order of the elements does not change the result" do
    elements = aspects_app_elements()
    expected = canonical(elem(analyze(elements), 0))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(elem(analyze(shuffled), 0)) == expected
    end
  end

  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          d.code == :aspect_not_enabled,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    (elements ++ links ++ diagnostics)
    |> Enum.map_join(&(CanonicalJson.encode!(&1) <> "\n"))
  end
end
