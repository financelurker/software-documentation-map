# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.Pointcut do
  @moduledoc """
  AspectJ pointcut expressions, as Spring AOP reads them: `parse/1` reads
  an expression into a tree, `match/2` checks it against the execution of
  a method (a join point), `print/1` writes a tree back.

  Supported designators:

    * `execution(annotations? modifiers? return-type declaring-type?.name(params) throws?)`
    * `within(type)`
    * `@annotation(type)`, `@within(type)`, `@target(type)`
    * `bean(name)`
    * `this(type)`, `target(type)`, `args(params)`, `@args(types)`
    * references to named pointcuts, such as `service()` or
      `com.shop.Pointcuts.audited(audited)`
    * `&&`, `||`, `!` (also `and`, `or`, `not`) and parentheses

  Types are patterns, see `SdmapAspectJ.TypePattern`. A type in
  `@annotation`, `this`, `args` and the like may be the name of a
  parameter of the advice, which `bindings` resolves to its type.

  To match, `prepare/2` readies a pointcut once, `on_class/4` reduces it
  to what a class leaves open, and `match/2` decides for a method that the
  class declares:

    * `:yes`, `:no`
    * `:maybe` where the outcome depends on the run (an argument that may
      have the type) or on what the caller does not know.
    * `{:maybe, reason}` where a part cannot be decided, such as a named
      pointcut that `resolve` does not know, but another part limits what
      is selected.
    * `{:unresolved, reason}` where nothing limits it.

  `unsupported/1` names the designators that Spring AOP does not support:
  `cflow`, `cflowbelow`, `if`, `call`, `get`, `set`, `handler`,
  `initialization` and other AspectJ designators. Spring never runs an
  advice whose pointcut has one.

  The input is untrusted and only parsed, never executed: an expression
  is at most #{4096} bytes long and nests at most #{32} levels deep.
  """

  alias SdmapAspectJ.TypePattern

  @max_length 4096
  @max_depth 32

  @runtime ~w(cflow cflowbelow if)
  @aspectj_only ~w(call get set handler initialization preinitialization staticinitialization
                   adviceexecution withincode lock unlock)
  @max_parts 10_000
  @above_arrays ~w(java.lang.Object java.lang.Cloneable java.io.Serializable)
  @modifiers ~w(public protected private static final synchronized native abstract
                default strictfp)

  @typedoc "A pointcut, as `parse/1` reads it."
  @type t ::
          {:and, t(), t()}
          | {:or, t(), t()}
          | {:not, t()}
          | {:execution, signature()}
          | {:within, TypePattern.t()}
          | {:at_annotation, TypePattern.t()}
          | {:at_within, TypePattern.t()}
          | {:at_target, TypePattern.t()}
          | {:at_args, [param()]}
          | {:bean, String.t()}
          | {:this, TypePattern.t()}
          | {:target, TypePattern.t()}
          | {:args, [param()]}
          | {:ref, String.t(), [String.t()]}
          | {:unsupported, String.t()}

  @typedoc """
  A parameter: `:any` for `..`, a type, or a type with annotations of the
  parameter itself, as in `@Valid (*)`.
  """
  @type param :: :any | TypePattern.t() | {:param, [TypePattern.annotation()], TypePattern.t()}

  @typedoc "The method pattern of `execution`; a modifier has whether it is negated."
  @type signature :: %{
          annotations: [TypePattern.annotation()],
          modifiers: [{boolean(), String.t()}],
          returns: TypePattern.t(),
          declaring: TypePattern.t() | nil,
          name: String.t(),
          params: [param()],
          throws: [TypePattern.t()]
        }

  @typedoc """
  A method that a class declares: name, parameter and return types,
  modifiers, and annotations (`type` and `values`) of the method. Types
  are fully qualified, with type arguments if they have any, arrays end in
  `[]`. Optional: `parameter_annotations`, a list for each parameter, and
  `throws`, the types it declares to throw (not known if left out).
  """
  @type method :: %{
          required(:name) => String.t(),
          required(:parameters) => [String.t()],
          required(:returns) => String.t(),
          required(:modifiers) => [String.t()],
          required(:annotations) => [map()],
          optional(:parameter_annotations) => [[map()]],
          optional(:throws) => [String.t()] | nil
        }

  @typedoc "A method that `method/1` readied for `match/2`."
  @opaque prepared_method :: map()

  @typedoc "A pointcut that `prepare/2` or `on_class/4` made."
  @opaque prepared :: %{tree: term(), limited: boolean(), class: map() | nil}

  @typedoc "The outcome of `match/2`."
  @type outcome :: :yes | :no | :maybe | {:maybe, String.t()} | {:unresolved, String.t()}

  @typedoc """
  Where an expression stands:

    * `bindings`: the parameters of the advice or named pointcut, by
      name, as types; `nil` if their names are not known
    * `package`: the package of the aspect, for simple type names
    * `scope`: what `resolve` needs to know to find a named pointcut
  """
  @type scope :: %{
          optional(:bindings) => %{String.t() => String.t()} | nil,
          optional(:package) => String.t() | nil,
          optional(:scope) => term()
        }

  @typedoc """
  Finds a named pointcut by the `scope` of the expression that names it,
  its name and its number of arguments.
  """
  @type resolve :: (term(), String.t(), non_neg_integer() -> {:ok, t(), scope()} | :error)

  ## Parsing

  @doc """
  Reads a pointcut expression.

      iex> SdmapAspectJ.Pointcut.parse("execution(* com.shop..*(..)) && !bean(*Admin*)")
      {:ok,
       {:and,
        {:execution,
         %{annotations: [], modifiers: [], returns: {:type, "*", nil, false, ""},
           declaring: {:type, "com.shop..*", nil, false, ""}, name: "*", params: [:any], throws: []}},
        {:not, {:bean, "*Admin*"}}}}

      iex> SdmapAspectJ.Pointcut.parse("within(com.shop..*) ||")
      {:error, "unexpected end of the expression"}
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(text) when is_binary(text) do
    cond do
      byte_size(text) > @max_length -> {:error, "longer than #{@max_length} bytes"}
      not String.valid?(text) -> {:error, "not valid UTF-8"}
      true -> parse_text(text)
    end
  end

  defp parse_text(text) do
    with {:ok, tokens} <- tokenize(text, []),
         {:ok, tree, []} <- parse_or(tokens, 0) do
      {:ok, tree}
    else
      {:ok, _tree, [_ | _]} -> {:error, "unexpected text after the expression"}
      {:error, _} = error -> error
    end
  end

  # Tokens: :and, :or, :not, :open, :close, {:call, name, argument text}.
  defp tokenize(<<>>, acc), do: {:ok, Enum.reverse(acc)}
  defp tokenize(<<c, rest::binary>>, acc) when c in ~c" \t\r\n", do: tokenize(rest, acc)
  defp tokenize("&&" <> rest, acc), do: tokenize(rest, [:and | acc])
  defp tokenize("||" <> rest, acc), do: tokenize(rest, [:or | acc])
  defp tokenize("!" <> rest, acc), do: tokenize(rest, [:not | acc])
  defp tokenize("(" <> rest, acc), do: tokenize(rest, [:open | acc])
  defp tokenize(")" <> rest, acc), do: tokenize(rest, [:close | acc])

  defp tokenize(text, acc) do
    {word, rest} = take_word(text, "")

    cond do
      word == "" ->
        {:error, "unexpected character #{inspect(String.first(text))}"}

      word == "and" ->
        tokenize(rest, [:and | acc])

      word == "or" ->
        tokenize(rest, [:or | acc])

      word == "not" ->
        tokenize(rest, [:not | acc])

      true ->
        call(word, String.trim_leading(rest), acc)
    end
  end

  defp call(word, "(" <> after_open, acc) do
    with {:ok, inner, rest} <- balanced(after_open, 1, "") do
      tokenize(rest, [{:call, word, String.trim(inner)} | acc])
    end
  end

  defp call(word, _rest, _acc), do: {:error, "expected ( after #{word}"}

  defp take_word(<<c, rest::binary>>, acc)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in ~c"_$.@*",
       do: take_word(rest, <<acc::binary, c>>)

  defp take_word(rest, acc), do: {acc, rest}

  defp balanced(<<>>, _depth, _acc), do: {:error, "missing )"}
  defp balanced(")" <> rest, 1, acc), do: {:ok, acc, rest}

  defp balanced(")" <> rest, depth, acc), do: balanced(rest, depth - 1, acc <> ")")

  defp balanced("(" <> _rest, depth, _acc) when depth >= @max_depth,
    do: {:error, "nested deeper than #{@max_depth} levels"}

  defp balanced("(" <> rest, depth, acc), do: balanced(rest, depth + 1, acc <> "(")

  defp balanced(<<c::utf8, rest::binary>>, depth, acc),
    do: balanced(rest, depth, <<acc::binary, c::utf8>>)

  defp parse_or(tokens, depth) do
    with {:ok, left, rest} <- parse_and(tokens, depth) do
      parse_or_rest(left, rest, depth)
    end
  end

  defp parse_or_rest(left, [:or | rest], depth) do
    with {:ok, right, rest} <- parse_and(rest, depth),
         do: parse_or_rest({:or, left, right}, rest, depth)
  end

  defp parse_or_rest(left, rest, _depth), do: {:ok, left, rest}

  defp parse_and(tokens, depth) do
    with {:ok, left, rest} <- parse_unary(tokens, depth) do
      parse_and_rest(left, rest, depth)
    end
  end

  defp parse_and_rest(left, [:and | rest], depth) do
    with {:ok, right, rest} <- parse_unary(rest, depth),
         do: parse_and_rest({:and, left, right}, rest, depth)
  end

  defp parse_and_rest(left, rest, _depth), do: {:ok, left, rest}

  defp parse_unary(_tokens, depth) when depth >= @max_depth,
    do: {:error, "nested deeper than #{@max_depth} levels"}

  defp parse_unary([:not | rest], depth) do
    with {:ok, inner, rest} <- parse_unary(rest, depth + 1), do: {:ok, {:not, inner}, rest}
  end

  defp parse_unary([:open | rest], depth) do
    case parse_or(rest, depth + 1) do
      {:ok, inner, [:close | rest]} -> {:ok, inner, rest}
      {:ok, _inner, _rest} -> {:error, "missing )"}
      error -> error
    end
  end

  defp parse_unary([{:call, name, text} | rest], _depth) do
    with {:ok, primitive} <- primitive(name, text), do: {:ok, primitive, rest}
  end

  defp parse_unary([], _depth), do: {:error, "unexpected end of the expression"}
  defp parse_unary([token | _], _depth), do: {:error, "unexpected #{describe(token)}"}

  defp describe(:close), do: ")"
  defp describe(token), do: Atom.to_string(token)

  defp primitive("execution", text), do: signature(text)
  defp primitive("within", text), do: type_argument(:within, text)
  defp primitive("@annotation", text), do: type_argument(:at_annotation, text)
  defp primitive("@within", text), do: type_argument(:at_within, text)
  defp primitive("@target", text), do: type_argument(:at_target, text)
  defp primitive("this", text), do: type_argument(:this, text)
  defp primitive("target", text), do: type_argument(:target, text)
  defp primitive("bean", ""), do: {:error, "bean takes one name"}
  defp primitive("bean", text), do: {:ok, {:bean, text}}
  defp primitive("args", text), do: types(:args, text)
  defp primitive("@args", text), do: types(:at_args, text)

  defp primitive(name, _text) when name in @runtime or name in @aspectj_only,
    do: {:ok, {:unsupported, name}}

  defp primitive("@" <> _ = name, _text), do: {:ok, {:unsupported, name}}

  defp primitive(name, text) do
    if String.contains?(name, "*") or String.ends_with?(name, "."),
      do: {:error, "unknown designator #{name}"},
      else: {:ok, {:ref, name, text |> String.split(",", trim: true) |> Enum.map(&String.trim/1)}}
  end

  defp type_argument(tag, text) do
    with {:ok, [_ | _] = tokens} <- TypePattern.tokenize(text),
         {:ok, type, rest} when rest == [] or hd(rest) == :comma <- TypePattern.any(tokens, 0) do
      if rest == [], do: {:ok, {tag, type}}, else: one_type(tag)
    else
      {:ok, []} ->
        one_type(tag)

      {:ok, _, [token | _]} ->
        {:error, "unexpected #{TypePattern.describe(token)} in #{tag_name(tag)}"}

      {:error, reason} ->
        {:error, "#{reason} in #{tag_name(tag)}"}
    end
  end

  defp one_type(tag), do: {:error, "#{tag_name(tag)} takes one type"}

  defp tag_name(tag), do: tag |> Atom.to_string() |> String.replace("at_", "@")

  defp types(tag, text) do
    with {:ok, tokens} <- TypePattern.tokenize(text),
         {:ok, params, []} <- params(tokens ++ [:close], []) do
      {:ok, {tag, params}}
    else
      {:ok, _, _} -> {:error, "unexpected ) in #{tag_name(tag)}"}
      {:error, reason} -> {:error, "#{reason} in #{tag_name(tag)}"}
    end
  end

  # Parameters up to the closing parenthesis.
  defp params([:close | rest], []), do: {:ok, [], rest}

  defp params(tokens, acc) do
    case param(tokens) do
      {:ok, param, [:comma | rest]} -> params(rest, [param | acc])
      {:ok, param, [:close | rest]} -> {:ok, Enum.reverse([param | acc]), rest}
      {:ok, _, [token | _]} -> {:error, "unexpected #{TypePattern.describe(token)}"}
      {:ok, _, []} -> {:error, "missing )"}
      error -> error
    end
  end

  defp param([{:word, ".."} | rest]), do: {:ok, :any, rest}

  # `@A (*)` is about the parameter, `(@A *)` and `@A *` about its type.
  defp param(tokens) do
    case TypePattern.annotations(tokens, 0) do
      {:ok, [_ | _] = annotations, [:open | _] = rest} ->
        with {:ok, type, rest} <- TypePattern.one(rest, 0),
             do: {:ok, {:param, annotations, type}, rest}

      _ ->
        TypePattern.any(tokens, 0)
    end
  end

  # execution(annotations? modifiers? return-type declaring.name(params) throws?)
  defp signature(text) do
    with {:ok, tokens} <- TypePattern.tokenize(text),
         {:ok, annotations, rest} <- TypePattern.annotations(tokens, 0),
         {modifiers, rest} = modifiers(rest, []),
         {:ok, returns, rest} <- TypePattern.one(rest, 0),
         {:ok, declaring, rest} <- TypePattern.one(rest, 0),
         {:ok, declaring, name, rest} <- method_name(declaring, rest),
         {:params, [:open | rest]} <- {:params, rest},
         {:ok, params, rest} <- params(rest, []),
         {:ok, throws} <- throws(rest) do
      {:ok,
       {:execution,
        %{
          annotations: annotations,
          modifiers: modifiers,
          returns: returns,
          declaring: declaring,
          name: name,
          params: params,
          throws: throws
        }}}
    else
      {:params, _} -> {:error, "missing parameters in #{inspect(text)}"}
      _ -> {:error, "cannot read the method pattern #{inspect(text)}"}
    end
  end

  defp modifiers([:not, {:word, word} | rest], acc) when word in @modifiers,
    do: modifiers(rest, [{true, word} | acc])

  defp modifiers([{:word, word} | rest], acc) when word in @modifiers,
    do: modifiers(rest, [{false, word} | acc])

  defp modifiers(rest, acc), do: {Enum.reverse(acc), rest}

  # The name follows a declaring type such as `a.B+` or `(a.B || a.C)`, or
  # is the last part of its name.
  defp method_name(declaring, [{:word, "." <> name} | rest]) do
    if name == "" or String.contains?(name, "."),
      do: {:error, "no name"},
      else: {:ok, declaring, name, rest}
  end

  defp method_name(declaring, rest) do
    with {declaring, name} <- split_name(declaring), do: {:ok, declaring, name, rest}
  end

  # "com.shop..*Service.find*" → {"com.shop..*Service", "find*"};
  # "com.shop..find" → {"com.shop..*", "find"}; "find*" → {nil, "find*"}.
  defp split_name({:type, qualified, nil, false, ""}) do
    case Regex.run(~r/\A(.*)\.([^.]+)\z/s, qualified) do
      [_, declaring, name] ->
        declaring = if String.ends_with?(declaring, "."), do: declaring <> ".*", else: declaring
        {{:type, declaring, nil, false, ""}, name}

      nil ->
        if String.contains?(qualified, "."), do: {:error, "no name"}, else: {nil, qualified}
    end
  end

  defp split_name({:not, type}) do
    case split_name(type) do
      {{:type, _, _, _, _} = declaring, name} -> {{:not, declaring}, name}
      _ -> {:error, "no name"}
    end
  end

  defp split_name(_), do: {:error, "no name"}

  defp throws([]), do: {:ok, []}

  defp throws([{:word, "throws"} | rest]) do
    case params(rest ++ [:close], []) do
      {:ok, [_ | _] = throws, []} -> {:ok, throws}
      _ -> {:error, "throws"}
    end
  end

  defp throws(_), do: {:error, "throws"}

  ## Printing

  @doc """
  Writes a pointcut as an expression that `parse/1` reads back.

      iex> {:ok, p} = SdmapAspectJ.Pointcut.parse("within(a.b..*)&&(bean(x)||!this(a.B))")
      iex> SdmapAspectJ.Pointcut.print(p)
      "within(a.b..*) && (bean(x) || !this(a.B))"
  """
  @spec print(t()) :: String.t()
  def print({:and, a, b}), do: "#{group(a, :and)} && #{right(b, :and)}"
  def print({:or, a, b}), do: "#{group(a, :or)} || #{right(b, :or)}"
  def print({:not, a}), do: "!" <> group(a, :not)
  def print({:execution, s}), do: "execution(#{print_signature(s)})"
  def print({:args, list}), do: "args(#{print_params(list)})"
  def print({:at_args, list}), do: "@args(#{print_params(list)})"
  def print({:ref, name, args}), do: "#{name}(#{Enum.join(args, ", ")})"
  def print({:unsupported, name}), do: "#{name}()"
  def print({:bean, name}), do: "bean(#{name})"
  def print({tag, type}), do: "#{tag_name(tag)}(#{TypePattern.print(type)})"

  # Operators group from the left: a right operand of the same operator
  # needs parentheses.
  defp right({op, _, _} = p, op), do: "(" <> print(p) <> ")"
  defp right(p, parent), do: group(p, parent)

  defp group({op, _, _} = p, parent) when op in [:and, :or] and op != parent,
    do: "(" <> print(p) <> ")"

  defp group({op, _, _} = p, :not) when op in [:and, :or], do: "(" <> print(p) <> ")"
  defp group(p, _parent), do: print(p)

  defp print_signature(s) do
    declaring = if s.declaring, do: TypePattern.operand(s.declaring) <> ".", else: ""

    annotations =
      if s.annotations == [], do: [], else: [TypePattern.print_annotations(s.annotations)]

    modifiers = for {negated, m} <- s.modifiers, do: if(negated, do: "!" <> m, else: m)
    throws = if s.throws == [], do: [], else: ["throws " <> print_params(s.throws)]

    (annotations ++
       modifiers ++
       [TypePattern.operand(s.returns), "#{declaring}#{s.name}(#{print_params(s.params)})"] ++
       throws)
    |> Enum.join(" ")
  end

  defp print_params(list), do: Enum.map_join(list, ", ", &print_param/1)

  defp print_param(:any), do: ".."
  defp print_param({:annotated, _, _} = type), do: "(#{TypePattern.print(type)})"

  defp print_param({:param, annotations, type}),
    do: "#{TypePattern.print_annotations(annotations)} (#{TypePattern.print(type)})"

  defp print_param(type), do: TypePattern.print(type)

  ## Preparing

  @doc """
  Readies a pointcut for matching: takes in named pointcuts and
  parameters. `scope` tells where the expression stands, `resolve` finds
  named pointcuts.
  """
  @spec prepare(t(), scope(), resolve()) :: prepared()
  def prepare(pointcut, scope \\ %{}, resolve \\ fn _, _, _ -> :error end) do
    {tree, _parts} = ready(pointcut, scope, %{resolve: resolve, stack: []}, 0)
    %{tree: tree, limited: limited?(tree), class: nil}
  end

  @doc "The designators of a pointcut that Spring AOP does not support, sorted."
  @spec unsupported(prepared()) :: [String.t()]
  def unsupported(prepared) do
    for({:open, :unsupported, name} <- leaves(prepared.tree), uniq: true, do: name) |> Enum.sort()
  end

  @doc "Whether a pointcut asks for a bean name (`:bean`) or for declared exceptions (`:throws`)."
  @spec uses?(prepared(), :bean | :throws) :: boolean()
  def uses?(prepared, :bean), do: Enum.any?(leaves(prepared.tree), &match?({:bean, _}, &1))

  def uses?(prepared, :throws),
    do: Enum.any?(leaves(prepared.tree), &match?({:execution, %{throws: [_ | _]}}, &1))

  defp leaves({op, a, b}) when op in [:and, :or], do: leaves(a) ++ leaves(b)
  defp leaves({:not, a}), do: leaves(a)
  defp leaves(leaf), do: [leaf]

  # Counts the parts: named pointcuts that use others twice would grow
  # without bound.
  defp ready(_pointcut, _scope, _ctx, parts) when parts >= @max_parts,
    do: {{:open, :unknown, "more than #{@max_parts} parts"}, parts}

  defp ready({op, a, b}, scope, ctx, parts) when op in [:and, :or] do
    {a, parts} = ready(a, scope, ctx, parts + 1)
    {b, parts} = ready(b, scope, ctx, parts)
    {{op, a, b}, parts}
  end

  defp ready({:not, a}, scope, ctx, parts) do
    {a, parts} = ready(a, scope, ctx, parts + 1)
    {{:not, a}, parts}
  end

  defp ready({:ref, name, args}, scope, ctx, parts) do
    key = {scope[:scope], name}

    cond do
      key in ctx.stack ->
        {{:open, :unknown, "cycle via #{name}"}, parts}

      length(ctx.stack) >= @max_depth ->
        {{:open, :unknown, "named pointcuts nested deeper than #{@max_depth} levels"}, parts}

      true ->
        case ctx.resolve.(scope[:scope], name, length(args)) do
          {:ok, pointcut, scope} ->
            ready(pointcut, scope, %{ctx | stack: [key | ctx.stack]}, parts + 1)

          :error ->
            {{:open, :unknown, "unknown pointcut #{name}"}, parts}
        end
    end
  end

  defp ready(leaf, scope, _ctx, parts), do: {ready_leaf(leaf, scope), parts + 1}

  defp ready_leaf({:unsupported, name}, _scope), do: {:open, :unsupported, name}
  defp ready_leaf({:bean, name}, _scope), do: {:bean, TypePattern.glob(name)}

  defp ready_leaf({:within, type}, scope),
    do: {:within, TypePattern.prepare(type, scope[:package])}

  defp ready_leaf({:execution, s}, scope) do
    package = scope[:package]

    {:execution,
     %{
       annotations: TypePattern.prepare_annotations(s.annotations, package),
       modifiers: s.modifiers,
       returns: TypePattern.prepare(s.returns, package),
       declaring: s.declaring && TypePattern.prepare(s.declaring, package),
       name: TypePattern.glob(s.name),
       params: Enum.map(s.params, &ready_param(&1, package)),
       throws: Enum.map(s.throws, &ready_param(&1, package))
     }}
  end

  # The other designators may name parameters of the advice.
  defp ready_leaf({tag, list}, scope) when is_list(list) do
    bound = Enum.map(list, &bound(&1, scope))

    case Enum.find(bound, &match?({:open, _, _}, &1)) do
      nil -> {tag, Enum.map(bound, &ready_param(&1, scope[:package]))}
      open -> open
    end
  end

  defp ready_leaf({tag, type}, scope) do
    case bound(type, scope) do
      {:open, _, _} = open -> open
      type when tag in [:this, :target] -> {:target, TypePattern.prepare(type, scope[:package])}
      type -> {tag, [{false, TypePattern.prepare(type, scope[:package]), []}]}
    end
  end

  defp ready_param(:any, _package), do: :any

  defp ready_param({:param, annotations, type}, package),
    do:
      {:param, TypePattern.prepare_annotations(annotations, package),
       TypePattern.prepare(type, package)}

  defp ready_param(type, package), do: TypePattern.prepare(type, package)

  defp bound({:type, name, nil, false, ""} = type, scope) do
    case Map.get(scope, :bindings, %{}) do
      %{^name => bound} ->
        %{binary: binary, suffix: suffix} = TypePattern.type(bound)
        {:type, binary, nil, false, suffix}

      nil ->
        if name =~ ~r/\A[a-z_]\w*\z/ and not TypePattern.primitive?(TypePattern.type(name)),
          do: {:open, :unknown, "unknown type of the parameter #{name}"},
          else: type

      _ ->
        type
    end
  end

  defp bound(type, _scope), do: type

  # Whether a pointcut limits what it selects, whatever its open parts are.
  defp limited?({:and, a, b}), do: limited?(a) or limited?(b)
  defp limited?({:or, a, b}), do: limited?(a) and limited?(b)
  defp limited?({:not, _}), do: false
  defp limited?({:open, _, _}), do: false
  defp limited?({:within, type}), do: type != {:any}
  defp limited?({:bean, name}), do: name != :one
  defp limited?({tag, params}) when tag in [:args, :at_args], do: params != [:any]

  defp limited?({:execution, s}),
    do:
      s.returns != {:any} or s.declaring not in [nil, {:any}] or s.name != :one or
        s.params != [:any] or s.annotations != [] or s.throws != []

  defp limited?(_), do: true

  ## Matching

  @doc """
  Reduces a prepared pointcut to what the class of a bean leaves open.
  `lookup` tells what is known about types, the class included; `bean` is
  its name, `nil` for none, or `:unknown`. `declaring` is the class or
  interface that declares the methods to match, if the class inherits
  them: `execution`, `within` and `@within` go by it, `target`, `@target`
  and `bean` by the class.
  """
  @spec on_class(
          prepared(),
          String.t(),
          String.t() | nil | :unknown,
          TypePattern.lookup(),
          String.t() | nil
        ) :: prepared()
  def on_class(prepared, class, bean, lookup, declaring \\ nil) do
    object = TypePattern.type(class)
    type = if declaring, do: TypePattern.type(declaring), else: object
    ctx = %{type: type, object: object, bean: bean, lookup: lookup}
    %{prepared | tree: reduce(prepared.tree, ctx), class: ctx}
  end

  @doc "Whether a pointcut that `on_class/4` reduced selects no method of the class."
  @spec none?(prepared()) :: boolean()
  def none?(%{tree: tree}), do: tree == :no or match?({:never, _}, tree)

  defp reduce({:and, a, b}, ctx) do
    case reduce(a, ctx) do
      :no -> :no
      a -> join(:and, a, reduce(b, ctx))
    end
  end

  defp reduce({:or, a, b}, ctx) do
    case reduce(a, ctx) do
      :yes -> :yes
      a -> join(:or, a, reduce(b, ctx))
    end
  end

  defp reduce({:not, a}, ctx) do
    a = reduce(a, ctx)
    if decided?(a), do: negate(a), else: {:not, a}
  end

  # The class of a nested class counts too.
  defp reduce({:within, type}, ctx) do
    ctx.type.binary
    |> enclosing()
    |> Enum.reduce(:no, &either(&2, TypePattern.match(type, TypePattern.type(&1), ctx.lookup)))
  end

  defp reduce({:at_within, annotations}, ctx), do: annotated(annotations, ctx.type, ctx)
  # Spring decides by the class of the bean.
  defp reduce({:at_target, annotations}, ctx), do: annotated(annotations, ctx.object, ctx)

  defp reduce({:bean, _}, %{bean: :unknown}), do: :maybe
  defp reduce({:bean, _}, %{bean: nil}), do: :no
  defp reduce({:bean, name}, ctx), do: yes_no(TypePattern.glob?(name, ctx.bean))

  defp reduce({:target, type}, ctx) do
    with :no <- TypePattern.match({:plus, type}, ctx.object, ctx.lookup),
         do: not_target(type, ctx)
  end

  defp reduce({:execution, s}, ctx) do
    if s.declaring == nil or TypePattern.match(s.declaring, ctx.type, ctx.lookup) == :yes do
      {:execution, %{s | declaring: nil}}
    else
      case declaring(s.declaring, ctx) do
        [] -> :no
        types -> {:execution, %{s | declaring: types}}
      end
    end
  end

  defp reduce(other, _ctx), do: other

  defp annotated(annotations, type, ctx),
    do:
      TypePattern.annotated(annotations, TypePattern.annotations_of(type, ctx.lookup), ctx.lookup)

  defp join(op, a, b) do
    cond do
      decided?(a) and decided?(b) -> if op == :and, do: both(a, b), else: either(a, b)
      op == :and and :no in [a, b] -> :no
      op == :or and :yes in [a, b] -> :yes
      true -> {op, a, b}
    end
  end

  defp decided?({:never, _}), do: true
  defp decided?({:open, _, _}), do: true
  defp decided?(tree), do: is_atom(tree)

  defp enclosing(class) do
    case Regex.run(~r/\A(.+)\$[^$]+\z/s, class) do
      [_, outer] -> [class | enclosing(outer)]
      nil -> [class]
    end
  end

  # A type that a sub-class might have: Spring takes that for a test at run
  # time, which fails for the bean, even where it is negated.
  defp not_target(type, ctx) do
    case info(type, ctx.lookup) do
      nil ->
        {:never, :maybe}

      info ->
        if info[:interface] == true or ctx.object.binary in info.supertypes,
          do: {:never, :no},
          else: :no
    end
  end

  # What is known about the type that a pattern names.
  defp info({:exact, names, "", _, _}, lookup), do: Enum.find_value(names, lookup)
  defp info(_, _lookup), do: nil

  # The types above the class that match, with whether surely and the
  # methods that they have: a method belongs to them too.
  defp declaring(pattern, ctx) do
    own = TypePattern.match(pattern, ctx.type, ctx.lookup)
    known = ctx.lookup.(ctx.type.binary) || %{supertypes: []}

    above =
      for name <- known.supertypes,
          name != ctx.type.binary,
          matched = TypePattern.match(pattern, TypePattern.type(name), ctx.lookup),
          matched != :no,
          do: {matched, methods(name, ctx.lookup)}

    if own == :no, do: above, else: [{own, :all} | above]
  end

  # The methods that a type declares or inherits, and whether these are all.
  defp methods(type, lookup) do
    known = lookup.(type) || %{supertypes: [], complete: false}
    lists = for name <- known.supertypes, do: (lookup.(name) || %{})[:methods]

    {lists |> Enum.reject(&is_nil/1) |> Enum.concat() |> Enum.uniq(),
     nil not in lists and Map.get(known, :complete, true)}
  end

  @doc """
  Whether advice that takes what a method returns as `type`
  (`returning = "order"`) runs for a method that declares `returns`.

      iex> lookup = fn _ -> nil end
      iex> SdmapAspectJ.Pointcut.returned("java.lang.Object", "void", lookup)
      :yes
      iex> SdmapAspectJ.Pointcut.returned("java.lang.Integer", "int", lookup)
      :yes
      iex> SdmapAspectJ.Pointcut.returned("java.lang.String", "void", lookup)
      :no
  """
  @spec returned(String.t(), String.t(), TypePattern.lookup()) :: outcome()
  def returned("java.lang.Object", _returns, _lookup), do: :yes
  def returned(_type, "void", _lookup), do: :no

  def returned(type, returns, lookup) do
    case TypePattern.parse(type) do
      {:ok, pattern} ->
        pattern = TypePattern.prepare(pattern, nil)
        argument(pattern, {TypePattern.type(returns), []}, %{lookup: lookup})

      {:error, _} ->
        :maybe
    end
  end

  @doc "Readies a method for `match/2`."
  @spec method(method()) :: prepared_method()
  def method(m) do
    last = length(m.parameters) - 1
    varargs = "varargs" in m.modifiers

    types =
      for {p, i} <- Enum.with_index(m.parameters), do: TypePattern.type(p, varargs and i == last)

    annotations =
      for list <- m[:parameter_annotations] || [], do: Enum.map(list, &TypePattern.annotation/1)

    %{
      name: m.name,
      erased: Enum.map(types, &erased/1),
      parameters: Enum.zip(types, Stream.concat(annotations, Stream.cycle([[]]))),
      returns: TypePattern.type(m.returns),
      modifiers: m.modifiers,
      annotations: Enum.map(m.annotations, &TypePattern.annotation/1),
      throws: m[:throws] && Enum.map(m.throws, &TypePattern.type/1)
    }
  end

  defp erased(type), do: type.binary <> String.replace(type.suffix, "…", "[]")

  @doc """
  Whether a pointcut that `on_class/4` reduced selects a method that the
  class declares.

      iex> alias SdmapAspectJ.Pointcut
      iex> {:ok, p} = Pointcut.parse("execution(public * com.shop..*Service.*(..)) && args(String)")
      iex> m = Pointcut.method(%{name: "find", parameters: ["java.lang.Object"], returns: "void",
      ...>   modifiers: ["public"], annotations: []})
      iex> p = p |> Pointcut.prepare() |> Pointcut.on_class("com.shop.OrderService", nil, fn _ -> nil end)
      iex> Pointcut.match(p, m)
      :maybe
  """
  @spec match(prepared(), prepared_method()) :: outcome()
  def match(prepared, method) do
    case eval(prepared.tree, method, prepared.class) do
      {:never, _} -> :no
      {:open, _, reason} when prepared.limited -> {:maybe, reason}
      {:open, _, reason} -> {:unresolved, reason}
      outcome -> outcome
    end
  end

  defp eval({:and, a, b}, m, ctx) do
    case eval(a, m, ctx) do
      :no -> :no
      a -> both(a, eval(b, m, ctx))
    end
  end

  defp eval({:or, a, b}, m, ctx) do
    case eval(a, m, ctx) do
      :yes -> :yes
      a -> either(a, eval(b, m, ctx))
    end
  end

  defp eval({:not, a}, m, ctx), do: a |> eval(m, ctx) |> negate()

  defp eval({:at_annotation, annotations}, m, ctx),
    do: TypePattern.annotated(annotations, m.annotations, ctx.lookup)

  defp eval({:args, params}, m, ctx), do: sequence(params, m.parameters, &argument(&1, &2, ctx))

  defp eval({:at_args, params}, m, ctx),
    do: sequence(params, m.parameters, &annotated_argument(&1, &2, ctx))

  defp eval({:execution, s}, m, ctx), do: execution(s, m, ctx.lookup)
  defp eval(outcome, _m, _ctx), do: outcome

  defp execution(s, m, lookup) do
    if TypePattern.glob?(s.name, m.name) and
         Enum.all?(s.modifiers, fn {negated, name} -> name in m.modifiers != negated end) do
      TypePattern.every(
        [
          fn -> declared(s, m, lookup) end,
          fn -> TypePattern.match(s.returns, m.returns, lookup) end,
          fn -> TypePattern.annotated(s.annotations, m.annotations, lookup) end,
          fn -> TypePattern.every(s.throws, &thrown(&1, m.throws, lookup)) end
        ],
        & &1.()
      )
    else
      :no
    end
  end

  # The parameters, and whether a matching type declares the method. A
  # method with other parameters may be the same one in a generic type.
  defp declared(%{declaring: nil} = s, m, lookup), do: params_match(s.params, m, lookup)

  defp declared(s, m, lookup) do
    own = params_match(s.params, m, lookup)

    Enum.reduce(s.declaring, :no, fn {matched, methods}, found ->
      either(found, both(matched, declared_in(methods, own, s, m, lookup)))
    end)
  end

  defp declared_in(:all, own, _s, _m, _lookup), do: own

  defp declared_in({methods, all?}, own, s, m, lookup) do
    found =
      for {name, parameters} <- methods,
          name == m.name,
          length(parameters) == length(m.erased),
          reduce: :no do
        found -> either(found, same_method(parameters, own, s, m, lookup))
      end

    if found == :no and not all?, do: both(:maybe, own), else: found
  end

  defp same_method(parameters, own, _s, %{erased: parameters}, _lookup), do: own

  defp same_method(parameters, own, s, m, lookup) do
    there = Enum.map(parameters, &{TypePattern.type(&1), []})
    both(:maybe, either(own, params_match(s.params, %{m | parameters: there}, lookup)))
  end

  defp params_match(params, m, lookup),
    do: sequence(params, m.parameters, &parameter(&1, &2, lookup))

  defp parameter({:param, annotations, type}, {known, own}, lookup),
    do:
      both(
        TypePattern.annotated(annotations, own, lookup),
        TypePattern.match(type, known, lookup)
      )

  defp parameter(type, {known, _own}, lookup), do: TypePattern.match(type, known, lookup)

  defp thrown(_pattern, nil, _lookup), do: :maybe
  defp thrown({:not, pattern}, throws, lookup), do: negate(thrown(pattern, throws, lookup))

  defp thrown(pattern, throws, lookup),
    do: Enum.reduce(throws, :no, &either(&2, TypePattern.match(pattern, &1, lookup)))

  # Patterns against types, from the right: how each tail of the types
  # matches the patterns so far. `:any` stands for any number of types.
  defp sequence([:any], _types, _fun), do: :yes

  defp sequence(patterns, types, fun) do
    tails = List.duplicate(:no, length(types)) ++ [:yes]

    patterns
    |> Enum.reverse()
    |> Enum.reduce(tails, fn
      :any, tails -> tails |> Enum.reverse() |> Enum.scan(&either/2) |> Enum.reverse()
      p, [_ | tails] -> Enum.zip_with(types, tails, &one_more(p, &1, &2, fun)) ++ [:no]
    end)
    |> hd()
  end

  defp one_more(_pattern, _type, :no, _fun), do: :no
  defp one_more(pattern, type, tail, fun), do: both(fun.(pattern, type), tail)

  # An argument has the declared type or one below it. A primitive one is
  # an Object or has the type that boxes it, nothing between.
  defp argument({:any}, _parameter, _ctx), do: :yes

  defp argument(pattern, {type, _}, %{lookup: lookup}) do
    boxed = TypePattern.boxed(type)
    wanted = boxed(pattern)

    cond do
      object?(pattern) -> :yes
      TypePattern.primitive?(type) -> TypePattern.match(wanted, boxed, lookup)
      TypePattern.match({:plus, wanted}, boxed, lookup) == :yes -> :yes
      true -> below(wanted, boxed, lookup)
    end
  end

  defp boxed({:exact, names, "", arguments, plus}) do
    names = Enum.map(names, &TypePattern.boxed(TypePattern.type(&1)).name)
    {:exact, names, "", arguments, plus}
  end

  defp boxed(pattern), do: pattern

  defp object?({:exact, names, "", _, _}), do: "java.lang.Object" in names
  defp object?(_), do: false

  # Whether a value of `type` may have the wanted type, which is not above
  # it: a type may be below both.
  defp below(wanted, type, lookup) do
    known = lookup.(type.binary)
    info = info(wanted, lookup)

    cond do
      type.suffix != "" ->
        :no

      match?({:exact, _, suffix, _, _} when suffix != "", wanted) ->
        maybe(type.name in @above_arrays)

      known[:final] == true ->
        :no

      is_list(known[:subtypes]) ->
        any_below(known.subtypes, wanted, lookup)

      is_list(info[:subtypes]) ->
        any_below(info.subtypes ++ info.supertypes, type.binary, lookup)

      true ->
        maybe(related?(info, known, type.binary))
    end
  end

  defp any_below(names, type, lookup) when is_binary(type),
    do:
      maybe(Enum.any?(names, &(&1 == type or type in ((lookup.(&1) || %{})[:supertypes] || []))))

  defp any_below(names, wanted, lookup),
    do:
      maybe(
        Enum.any?(
          names,
          &(TypePattern.match({:plus, wanted}, TypePattern.type(&1), lookup) != :no)
        )
      )

  # Types outside of the software: one below another, or two of which at
  # least one is an interface and none is final.
  defp related?(wanted, known, type) do
    wanted == nil or known == nil or type in wanted.supertypes or
      (wanted[:final] != true and true in [wanted[:interface], known[:interface]])
  end

  # The object that is passed has the annotation, if all types it may have
  # do.
  defp annotated_argument({:any}, _parameter, _ctx), do: :yes

  defp annotated_argument(pattern, {type, _}, %{lookup: lookup}) do
    known = lookup.(type.binary)

    cond do
      type.suffix != "" or TypePattern.primitive?(type) ->
        :no

      known[:final] == true or is_list(known[:subtypes]) ->
        [type.binary | known[:subtypes] || []]
        |> Enum.map(&annotated_type(pattern, TypePattern.type(&1), lookup))
        |> Enum.reduce(&if(&1 == &2, do: &1, else: :maybe))

      true ->
        :maybe
    end
  end

  defp annotated_type(pattern, type, lookup) do
    annotations = TypePattern.annotations_of(type, lookup)
    TypePattern.annotated([{false, pattern, []}], annotations, lookup)
  end

  defp yes_no(true), do: :yes
  defp yes_no(false), do: :no

  defp maybe(true), do: :maybe
  defp maybe(false), do: :no

  defp both(:no, _), do: :no
  defp both(_, :no), do: :no
  defp both({:never, _} = n, _), do: n
  defp both(_, {:never, _} = n), do: n
  defp both({:open, _, _} = o, _), do: o
  defp both(_, {:open, _, _} = o), do: o
  defp both(a, b), do: TypePattern.both(a, b)

  defp either(:yes, _), do: :yes
  defp either(_, :yes), do: :yes
  defp either({:never, _} = n, _), do: n
  defp either(_, {:never, _} = n), do: n
  defp either({:open, _, _} = o, _), do: o
  defp either(_, {:open, _, _} = o), do: o
  defp either(a, b), do: TypePattern.either(a, b)

  defp negate({:never, negated}), do: negated
  defp negate({:open, _, _} = open), do: open
  defp negate(outcome), do: TypePattern.negate(outcome)
end
