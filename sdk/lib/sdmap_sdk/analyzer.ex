# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Analyzer do
  @moduledoc """
  Behaviour of analyzers: plugins that build the map from the snapshot.

  An analyzer is a pure function of its input. It MUST NOT read files, the
  network, the clock or the environment, and MUST return the same result for
  the same input, whatever order its input lists are in. It only parses the
  snapshot's content and never executes or loads it. The one exception is
  `progress` in its input: it MAY call it to say how far it has got, but its
  result MUST NOT depend on that call.

  SDMap runs analyzers one after another and passes each one the elements
  and links found so far. The order follows from what each analyzer
  `c:provides/0` and `c:reads/0`, never from the names of other
  analyzers: an analyzer runs after every analyzer that provides a kind
  of fact it reads, and after the analyzers it `c:requires/0`. A kind is
  an element type (`"operation"`), a link type (`"exposes"`), or an
  element type and the name of an attribute or layer that an enrichment
  adds to such elements (`"function.spring"`). An element or link type of
  contracts may name their technology after a colon (`"requests:grpc"`);
  without one, it stands for all of them. Two analyzers that both
  provide and read a kind, because each adds what the other has not
  found, such as tables, do not wait for each other on that kind. Other
  ties go by type, so the order depends only on the analyzers.

  Analyzers that the configuration does not list start on their own when
  they say they apply (`c:applies?/1`), so that, for example, a framework
  analyzer runs whenever a language analyzer found that framework. It can
  build on the language analyzer's elements and add layers and attributes
  to them with `SdmapSdk.Enrichment`.

  A problem with part of the input is reported as a warning in the
  contribution, and the analyzer goes on. An error stops only this analyzer.
  """

  @typedoc """
  Reports how far an analyzer has got: items done, their total and their
  unit (see `SdmapSdk.Analyzer.Input`).
  """
  @type progress :: (non_neg_integer(), pos_integer(), String.t() -> :ok)

  @doc "The progress function that does nothing, the default of an input."
  @spec no_progress(non_neg_integer(), pos_integer(), String.t()) :: :ok
  def no_progress(_done, _total, _unit), do: :ok

  @doc """
  The `nested` function that gives progress functions that do nothing,
  the default of an input.
  """
  @spec no_nested(String.t()) :: progress()
  def no_nested(_name), do: &no_progress/3

  @doc """
  Opens the files of the source `source_id`: returns a function that reads
  a file by its `path` in the source, the `path` of a file element such as
  a `resource_file`, however the source stores it (the input's
  `file_reader`, see `c:SdmapSdk.Connector.file_reader/1`). Without one,
  a file is the item of that key. Open a source once and read all the
  files you need through the function.

      iex> input = %SdmapSdk.Analyzer.Input{
      ...>   sources: [],
      ...>   read: fn "app", "priv/a.txt" -> {:ok, "a"} end,
      ...>   elements: [],
      ...>   links: [],
      ...>   options: %{}
      ...> }
      iex> {:ok, read} = SdmapSdk.Analyzer.file_reader(input, "app")
      iex> read.("priv/a.txt")
      {:ok, "a"}
      iex> zip = %{input | file_reader: fn "app" -> {:ok, &{:ok, "entry " <> &1}} end}
      iex> {:ok, read} = SdmapSdk.Analyzer.file_reader(zip, "app")
      iex> read.("x")
      {:ok, "entry x"}
  """
  @spec file_reader(SdmapSdk.Analyzer.Input.t(), String.t()) ::
          {:ok, SdmapSdk.Connector.file_reader()} | {:error, SdmapSdk.Diagnostic.t()}
  def file_reader(%{file_reader: nil, read: read}, source_id), do: {:ok, &read.(source_id, &1)}
  def file_reader(%{file_reader: open}, source_id), do: open.(source_id)

  @doc """
  Maps `fun` over `items`, such as the sources (artifacts) an analyzer
  works on, and reports them to the input's `progress` in `unit` as they
  are done, in order. `fun` gets each item and the input with `progress`
  set to `nested` of the item's name (`name`), so that what it reports
  shows under the analyzer's own bar. With more than one item, the items
  are worked on at the same time, each in a process of its own, so `fun`
  must not depend on the process it runs in; what it raises or throws is
  raised or thrown here. Returns what `fun` returns, in order; the result
  does not depend on the progress or on the number of schedulers.
  """
  @spec map_nested(
          SdmapSdk.Analyzer.Input.t(),
          [item],
          String.t(),
          (item -> String.t()),
          (item, SdmapSdk.Analyzer.Input.t() -> result)
        ) :: [result]
        when item: term(), result: term()
  def map_nested(input, items, unit, name, fun) do
    total = length(items)
    if total > 0, do: input.progress.(0, total, unit)
    work = fn item -> fun.(item, %{input | progress: input.nested.(name.(item))}) end

    results =
      case items do
        [item] -> [work.(item)]
        _ -> SdmapSdk.Parallel.stream(items, work)
      end

    for {result, done} <- Enum.with_index(results, 1) do
      input.progress.(done, total, unit)
      result
    end
  end

  @doc "The analyzer type, as used in the configuration."
  @callback type() :: String.t()

  @doc "The SDK version the analyzer was written for. See `SdmapSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc "The types of the analyzers that must run before this one."
  @callback requires() :: [String.t()]

  @doc """
  Whether the analyzer can work on the input, which holds the snapshot's
  sources and what earlier analyzers found; `options` are empty. SDMap asks
  every analyzer that is not listed in the configuration once, when its
  turn in the order comes, and runs it if it answers `true`. A listed
  analyzer always runs.

  Like `analyze/1`, it MUST be a pure function of its input. It should be
  cheap: look at source types or at elements, not at items' bytes. It
  should look only at kinds the analyzer `reads/0`: analyzers that read
  nothing the others provide are asked, and run, at the same time, on the
  map as it was before them. An analyzer that does not implement it runs
  only if it is listed.
  """
  @callback applies?(SdmapSdk.Analyzer.Input.t()) :: boolean()

  @doc """
  The kinds of facts the analyzer adds (see the module documentation):
  the types of the elements and links it creates, and `type.name` for
  each attribute or layer `name` it adds to elements of `type` with an
  enrichment, such as `"screen.diagnostics"`. SDMap leaves out a
  contribution with a kind that is not listed, so that every analyzer
  that reads it can rely on running after it.
  """
  @callback provides() :: [String.t()]

  @doc """
  The kinds of facts, found by other analyzers, that the analyzer's
  result or `c:applies?/1` depends on, such as `"template"` or
  `"function.spring"`. It runs after every analyzer that provides one of
  them, and after SDMap's own `matches` links if it reads `"matches"`.
  An analyzer that provides none of them does not hold it back.
  """
  @callback reads() :: [String.t()]

  @doc """
  The kinds of facts the analyzer adds only where no other analyzer
  added them, as a fallback, such as `"requests:grpc"` for calls of gRPC
  stubs that no framework analyzer linked. It runs after every analyzer
  that provides one of them, and they never wait for it. These kinds
  count as provided and read. By default none.
  """
  @callback fills() :: [String.t()]

  @optional_callbacks applies?: 1, fills: 0

  @doc """
  Checks the analyzer's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmapSpec.error()]}

  @doc "Analyzes the input and returns what it found."
  @callback analyze(SdmapSdk.Analyzer.Input.t()) ::
              {:ok, SdmapSdk.Analyzer.Contribution.t()} | {:error, SdmapSdk.Diagnostic.t()}

  defmodule SnapshotSource do
    @moduledoc "A source as recorded in the snapshot, with its items."
    @enforce_keys [:id, :type, :mode, :items]
    defstruct [:id, :type, :mode, :items]

    @typedoc """
    Items carry their `key`, `sha256` digest, `size` in bytes, and `origin`
    and `revision` as recorded in the snapshot manifest.
    """
    @type t :: %__MODULE__{
            id: String.t(),
            type: String.t(),
            mode: :frozen | :pinned | :refreshed,
            items: [
              %{
                key: String.t(),
                sha256: String.t(),
                size: non_neg_integer(),
                origin: String.t(),
                revision: String.t()
              }
            ]
          }
  end

  defmodule Input do
    @moduledoc """
    What an analyzer gets.

    * `sources`: the snapshot's sources, sorted by id
    * `read`: reads an item's bytes, given source id and item key
    * `file_reader`: opens the files of a source, given its id (see
      `c:SdmapSdk.Connector.file_reader/1`); use it through
      `file_reader/2`. Without it (`nil`), a file is the item of that key
    * `elements`, `links`: what earlier analyzers found, in map order
    * `options`: the analyzer's options from the configuration
    * `dialects`: the dialects (`SdmapSdk.Dialect`) with their options, for
      an analyzer that hosts them, such as `html`; empty otherwise. The
      analyzer passes them to `SdmapSdk.Dialect.run/3`, which picks those of
      a document's language.
    * `analyzers`: the types of the analyzers of this build, sorted: those
      that SDMap knows and the configuration does not exclude, whether or
      not they apply. It follows from the configuration alone. An analyzer
      that marks code of another language (`embedded_code`) reads it to
      leave what that language's analyzer reports to it: the analyzer of
      a language has the language's name as its type, such as `js`.
    * `progress`: a function to call with how far the analyzer has got:
      the items done, their total and their unit (a plural noun, such as
      `"classes"`), for a progress bar. It returns `:ok` and nothing the
      result may depend on, and it may be called from any process. By
      default it does nothing.
    * `nested`: for work inside one of the items of `progress`, such as
      the classes of one source while `progress` counts the sources: a
      function that takes the name of that item (`"app"`) and returns a
      progress function like `progress`, for a bar under the analyzer's
      own. Its rules are those of `progress`. By default the functions it
      returns do nothing.
    """
    @enforce_keys [:sources, :read, :elements, :links, :options]
    defstruct [
      :sources,
      :read,
      :elements,
      :links,
      :options,
      file_reader: nil,
      dialects: [],
      analyzers: [],
      progress: &SdmapSdk.Analyzer.no_progress/3,
      nested: &SdmapSdk.Analyzer.no_nested/1
    ]

    @type t :: %__MODULE__{
            sources: [SnapshotSource.t()],
            read: (String.t(), String.t() -> {:ok, binary()} | {:error, SdmapSdk.Diagnostic.t()}),
            elements: [SdmapSdk.Element.t()],
            links: [SdmapSdk.Link.t()],
            options: map(),
            file_reader:
              (String.t() ->
                 {:ok, SdmapSdk.Connector.file_reader()} | {:error, SdmapSdk.Diagnostic.t()})
              | nil,
            dialects: [SdmapSdk.Dialect.entry()],
            analyzers: [String.t()],
            progress: SdmapSdk.Analyzer.progress(),
            nested: (String.t() -> SdmapSdk.Analyzer.progress())
          }
  end

  defmodule Contribution do
    @moduledoc """
    What an analyzer found: new elements and links, enrichments of elements
    found by earlier analyzers, and warnings. Order does not matter; SDMap
    sorts.

    SDMap leaves out the whole contribution, and reports why, if an element
    has the id of an existing element, a link's ends do not exist, an
    enrichment names an element that earlier analyzers did not find, or an
    enrichment sets an attribute that the element already has or that
    another enrichment in the contribution also sets.
    """
    defstruct elements: [], links: [], enrichments: [], diagnostics: []

    @type t :: %__MODULE__{
            elements: [SdmapSdk.Element.t()],
            links: [SdmapSdk.Link.t()],
            enrichments: [SdmapSdk.Enrichment.t()],
            diagnostics: [SdmapSdk.Diagnostic.t()]
          }
  end
end
