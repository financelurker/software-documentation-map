# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Aspects do
  @moduledoc """
  The frames that cross-cutting behaviour draws around a method or a
  call (see the specification's "Cross-cutting behaviour"), the same in
  every diagram: the activities and sequences of the web map and the
  Mermaid sequence diagrams (`SdmapUml.Sequence`).

  `entry/2` describes one `intercepts` link; `frames/1` turns the entries
  that apply at one place into frames, from the outside in, as
  `SdmapSdk.Aspect.Index.outside_in/1` sorts their links: by `stage`, then
  by `order` (links without one last), then by the link.

  A frame has a label, which names the code that runs (`«concern»` for an
  interceptor that a framework provides, `Class.method` for code), a
  kind (`"framework"` or `"code"`) and a detail: its phase and the
  settings of the link, such as `around · propagation requires_new`, the
  classes it holds for if these are not all (`objects/1`), with
  whether it goes on to what it intercepts, if not always (`never
  proceeds`, `may not proceed`). Where only the run decides whether the
  code intercepts (a `heuristic` link), or code outside it may not go on,
  the label says so: `AuditAspect.check (possible)`; behind code that never
  goes on, `AuditAspect.check (never runs)`. `mark/1` says the same of the
  place itself.

  Methods of one class that intercept the same place with the same stage,
  mechanism and pattern (such as `preHandle` and `afterCompletion` of a
  `HandlerInterceptor`) make one frame, named after the class, whose
  detail lists each method with its phase, in the order the phases run.

  **Callbacks.** Where a method reads or writes data through the life of
  entity objects (a `reads` or `writes` link with `lifecycle`), the
  callbacks that run there (rule 8 of the specification's "Following a
  chain", `SdmapSdk.Aspect.Index.lifecycle/2`) make one frame round each
  call of the method: `callbacks/2` gives them by method, with the
  entities and events in the label and the callbacks that run before and
  after the access.
  """

  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Link

  @typedoc """
  One `intercepts` link as a frame: the link, the class (id and name) and
  method name of the code that runs, if it is a method, whether that code
  runs, and the frame as `[label, kind, detail]`.
  """
  @type entry :: %{
          link: Link.t(),
          class: {String.t(), String.t()} | nil,
          method: String.t() | nil,
          runs: Index.runs(),
          json: [String.t()]
        }

  @typedoc "A frame: `[label, kind, detail]` and the entries it stands for."
  @type frame :: %{json: [String.t()], entries: [entry()]}

  @doc "An `intercepts` link as an entry, with the elements of the map by id."
  @spec entry(Link.t(), %{String.t() => SdmapSdk.Element.t()}) :: entry()
  def entry(%Link{from: from, attributes: a} = link, by_id) do
    code = by_id[from]
    framework? = framework?(code)

    {label, class, method} =
      case code do
        %{type: "function"} = m ->
          method_label(m, by_id)

        %{attributes: %{"aspect" => %{"concerns" => [c | _]}}} when framework? ->
          {"«#{c}»", nil, nil}

        %{name: name} ->
          {name, nil, nil}

        nil ->
          {"?", nil, nil}
      end

    detail = [phase(a) | proceeds(a) ++ settings(a)] |> Enum.join(" · ")
    runs = if a["heuristic"], do: :possible, else: :always
    json = [label <> mark(runs), (framework? && "framework") || "code", detail]
    %{link: link, class: class, method: method, runs: runs, json: json}
  end

  @doc "What a diagram adds to the name of something that does not surely run."
  @spec mark(Index.runs()) :: String.t()
  def mark(:always), do: ""
  def mark(:possible), do: " (possible)"
  def mark(:never), do: " (never runs)"

  defp proceeds(%{"proceeds" => "never"}), do: ["never proceeds"]
  defp proceeds(%{"proceeds" => "possible"}), do: ["may not proceed"]
  defp proceeds(_attributes), do: []

  @doc "The entry as one that may run or not."
  @spec possible(entry()) :: entry()
  def possible(%{link: link} = entry) do
    link = %{link | attributes: Map.put(link.attributes, "heuristic", true)}
    marked(%{entry | link: link}, :possible)
  end

  # An entry behind the others of its place. Code that runs only on a
  # failure says so with its phase.
  defp behind(entry, runs) do
    failing? = runs == :possible and phase(entry.link.attributes) == "after_throwing"

    if runs == entry.runs or failing?, do: entry, else: marked(entry, runs)
  end

  defp marked(entry, runs) do
    label = &(String.replace_suffix(&1, mark(entry.runs), "") <> mark(runs))
    %{entry | runs: runs, json: List.update_at(entry.json, 0, label)}
  end

  @doc "Whether an element is an interceptor that a framework provides."
  @spec framework?(SdmapSdk.Element.t() | nil) :: boolean()
  def framework?(code), do: match?(%{type: "component", key: "aspect " <> _}, code)

  @doc "The phase of an `intercepts` link, `around` if it names none."
  @spec phase(map()) :: String.t()
  def phase(attributes), do: attributes["phase"] || "around"

  defp method_label(%{name: name, parent: parent}, by_id) do
    method = name |> String.split("(") |> hd()

    case by_id[parent] do
      %{name: class} -> {class <> "." <> method, {parent, class}, method}
      _ -> {method, nil, nil}
    end
  end

  # The settings of a link: its pattern, and the values of the attributes
  # named after a framework or concern, in the order of their names.
  @known ~w(phase mechanism binding side event order global heuristic pattern proceeds scope
             stage)
  defp settings(a) do
    pattern = if a["pattern"], do: [a["pattern"]], else: []

    named =
      for {k, v} <- Enum.sort(a), k not in @known, is_map(v), {sk, sv} <- Enum.sort(v) do
        if sv == true, do: sk, else: "#{sk} #{value(sv)}"
      end

    pattern ++ named ++ List.wrap(objects(a))
  end

  @shown 3

  @doc """
  For an `intercepts` link that holds only for the objects of some classes
  (`scope.objects`), these by their short names, such as
  `on objects of Orders, Invoices`: the first #{@shown} and how many more there
  are. Nil for any other link.
  """
  @spec objects(map()) :: String.t() | nil
  def objects(%{"scope" => %{"objects" => keys}}) do
    names = for key <- Enum.take(keys, @shown), do: key |> String.split(".") |> List.last()
    more = length(keys) - @shown
    names = if more > 0, do: names ++ ["#{more} more"], else: names
    "on objects of " <> Enum.join(names, ", ")
  end

  def objects(_attributes), do: nil

  defp value(v) when is_binary(v), do: v
  defp value(v) when is_list(v), do: Enum.map_join(v, ", ", &value/1)
  defp value(v), do: inspect(v)

  @doc """
  The ids of the code that a frame's entries stand for, without what
  never runs: what runs before the call, and what runs after it.
  """
  @spec code(frame()) :: {[String.t()], [String.t()]}
  def code(%{entries: entries}) do
    {before, later} = Enum.split_with(entries, &before?(&1.link))
    {running(before), running(later)}
  end

  defp running(entries), do: for(e <- entries, e.runs != :never, do: e.link.from)

  @doc """
  The frames of the entries that apply at one place, from the outside in.
  An entry that repeats the code and frame of another is left out.
  """
  @spec frames([entry()]) :: [frame()]
  def frames(entries) do
    by_link = Map.new(entries, &{&1.link, &1})

    {runs, _place} = by_link |> Map.keys() |> Index.runs()

    runs
    |> Enum.map(fn {link, runs} -> behind(by_link[link], runs) end)
    |> Enum.uniq_by(&{&1.link.from, &1.json})
    |> merge()
  end

  # Methods of one class that intercept the same place alike become one
  # frame, where the first of them is.
  defp merge(entries) do
    groups = Enum.group_by(entries, &group/1)

    entries
    |> Enum.uniq_by(&group/1)
    |> Enum.map(fn first ->
      case groups[group(first)] do
        [only] -> %{json: only.json, entries: [only]}
        all -> merged(first, all)
      end
    end)
  end

  defp group(%{class: nil} = entry), do: entry

  defp group(%{class: class, link: %{to: to, attributes: a} = link}),
    do: {class, Index.stage(link), a["mechanism"], a["pattern"], to}

  # The phases of a merged frame in the order they run.
  @phases %{
    "before" => 0,
    "around" => 1,
    "after_returning" => 2,
    "after_throwing" => 3,
    "after" => 4
  }

  defp merged(%{class: {_, class}, json: [_, kind, _], link: %{attributes: a}}, all) do
    all = Enum.sort_by(all, &{Map.get(@phases, phase(&1.link.attributes), 9), &1.json})
    runs = all |> Enum.map(& &1.runs) |> Enum.uniq()
    label = if match?([_], runs), do: mark(hd(runs)), else: ""

    phases =
      for %{method: method, link: %{attributes: a}} = e <- all do
        mark = if label == "", do: mark(e.runs), else: ""
        Enum.join([method <> mark <> " " <> phase(a) | proceeds(a)], ", ")
      end

    %{json: [class <> label, kind, Enum.join(phases ++ settings(a), " · ")], entries: all}
  end

  @typedoc """
  The callbacks round an access through the life of entity objects: the
  label (`Callbacks · Order`), the events the access goes through
  (`persist`, `update`, `remove`, `load`, sorted), the class names of the
  entities the access names (sorted), and the entries of the callbacks
  that run before and after it, each from the outside in.
  """
  @type callbacks :: %{
          label: String.t(),
          entities: [String.t()],
          events: [String.t()],
          before: [entry()],
          after: [entry()]
        }

  @doc """
  The callbacks round the accesses (`reads` and `writes` links with
  `lifecycle`) among `links`, by the id of the method that accesses: one
  frame for each different set of callbacks, sorted. Methods without any
  are left out. `access` reads the map for
  `SdmapSdk.Aspect.Index.lifecycle/2`; without it, `links` and the
  elements `by_id` are the whole map. The elements of the callbacks, and
  the classes of callback methods, must be among `by_id` for their names.
  """
  @spec callbacks(%{String.t() => SdmapSdk.Element.t()}, [Link.t()], Index.access() | nil) :: %{
          String.t() => [callbacks()]
        }
  def callbacks(by_id, links, access \\ nil) do
    accesses =
      for %Link{type: t, attributes: %{"lifecycle" => [_ | _]}} = l <- links,
          t in ["reads", "writes"],
          do: l

    if accesses == [] do
      %{}
    else
      access = access || access(by_id, links)

      accesses
      |> Enum.flat_map(&framed(access, &1, by_id))
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {id, frames} ->
        {id, frames |> Enum.uniq_by(&json/1) |> Enum.sort_by(&json/1)}
      end)
    end
  end

  # How `SdmapSdk.Aspect.Index.lifecycle/2` reads the map in memory.
  defp access(by_id, links) do
    intercepts = Enum.group_by(for(%Link{type: "intercepts"} = l <- links, do: l), & &1.to)

    represented_by =
      Enum.group_by(for(%Link{type: "represents"} = l <- links, do: l), & &1.to, & &1.from)

    mapped_by = Enum.group_by(for(%Link{type: "maps"} = l <- links, do: l), & &1.to, & &1.from)

    %{
      element: &Map.get(by_id, &1),
      intercepts_to: &Map.get(intercepts, &1, []),
      represented_by: &Map.get(represented_by, &1, []),
      mapped_by: &Map.get(mapped_by, &1, [])
    }
  end

  defp framed(access, link, by_id) do
    case lifecycle_frame(access, link, by_id) do
      nil -> []
      frame -> [{link.from, frame}]
    end
  end

  defp lifecycle_frame(access, %Link{attributes: %{"lifecycle" => lifecycle}} = link, by_id) do
    case Index.lifecycle(access, link) do
      {[], []} ->
        nil

      {before, later} ->
        classes = Enum.map(before ++ later, & &1.to) |> Enum.uniq()
        keys = for id <- classes, %{key: key} <- [by_id[id]], do: key
        names = for id <- classes, %{name: name} <- [by_id[id]], do: name

        events =
          for %{"entity" => e, "events" => es} <- lifecycle,
              e in keys,
              ev <- es,
              uniq: true,
              do: ev

        %{
          label: "Callbacks · " <> (names |> Enum.uniq() |> Enum.sort() |> Enum.join(", ")),
          entities: lifecycle |> Enum.map(& &1["entity"]) |> Enum.uniq() |> Enum.sort(),
          events: Enum.sort(events),
          before: Enum.map(before, &callback(&1, by_id)),
          after: Enum.map(later, &callback(&1, by_id))
        }
    end
  end

  # A callback as an entry; one that a framework provides goes by its
  # name (`Hibernate Envers`), since its concern (`audit`) may be that of
  # another one.
  defp callback(link, by_id) do
    case entry(link, by_id) do
      %{json: [_, "framework", detail]} = e when is_map_key(by_id, link.from) ->
        %{e | json: [by_id[link.from].name, "framework", detail]}

      e ->
        e
    end
  end

  @doc """
  Callbacks as the web map draws their frame: `[label, "callbacks",
  events, before, after]`, where `events` joins the events and `before`
  and `after` the names of the callbacks (as `entry/2` labels them),
  each with ", ".
  """
  @spec json(callbacks()) :: [String.t()]
  def json(%{label: label, events: events, before: before, after: later}),
    do: [label, "callbacks", Enum.join(events, ", "), names(before), names(later)]

  defp names(entries), do: Enum.map_join(entries, ", ", &hd(&1.json))

  @doc "Whether a phase runs before the code it intercepts, or around it."
  @spec before?(Link.t()) :: boolean()
  def before?(%Link{attributes: a}), do: phase(a) in ["before", "around"]
end
