# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Index.Files do
  @moduledoc """
  An `SdmapCore.Query.Index` kept in files, so that a question reads only
  the rows it needs instead of the whole map (see `SdmapCore.QueryStore`).

  One index is a folder with these files:

      values.bin  per row `{key, value}` in the external term format
                  (`:deterministic`), one after the other, in the order of
                  the encoded keys; the key is in it, so that a row read is
                  known to be the one asked for
      hash.bin    the hash table of the rows: per slot 16 bytes, the check
                  of the row's encoded key, the offset and the size of the
                  row in values.bin (unsigned, big-endian: 32, 64, 32 bits),
                  or zeros if the slot is empty
      ids.bin     the ids of all elements, sorted, 64 bytes each
      search.bin  the lowercase keys and names, as in the index in memory
      starts.bin  per element of the search, its offset in search.bin (64 bits)
      infos.bin   per element of the search `{id, key, type, lowercase key,
                  lowercase name}`, in the external term format
      infos.idx   per element of the search: offset and size in infos.bin

  A row is found through the hash table: its slot is the `:erlang.phash2/2`
  of the encoded key, or the next free one (linear probing). The table has
  at least twice as many slots as rows, a power of two. A lookup reads
  the slot and, if the check matches, the row: mostly two reads with
  `:file.pread/3`. Both hashes are portable, the rows are sorted and
  encoded with `:deterministic`, and the slots are filled in the order of
  the keys, so the same rows give the same bytes.

  The files are SDMap's own, but they are read as untrusted data: each
  offset is checked against the size of its file, each term is decoded
  with `:safe` and must have the form its row has. A file that breaks this
  raises `SdmapCore.Query.Index.Files.Invalid`, which the caller turns into
  a reported error; nothing is loaded as code and no atoms are created.
  """

  alias SdmapSdk.{Element, Link}

  defmodule Invalid do
    @moduledoc "An index file that is not what `SdmapCore.Query.Index.Files.write/2` wrote."
    defexception [:message]
  end

  @enforce_keys [:dir, :fds, :sizes, :slots, :ids]
  defstruct @enforce_keys

  @typedoc """
  An open index: its folder, the open files (or their content, see
  `open/3`), their sizes and the numbers of slots and ids.
  """
  @type t :: %__MODULE__{
          dir: Path.t(),
          fds: %{atom() => :file.io_device() | binary()},
          sizes: %{atom() => non_neg_integer()},
          slots: pos_integer(),
          ids: non_neg_integer()
        }

  @files ~w(values hash ids search starts infos)a
  @slot 16
  @id 64

  @doc "The files of an index, without their folder."
  @spec file_names() :: [String.t()]
  def file_names, do: Enum.map(@files, &file_name/1) ++ ["infos.idx"]

  defp file_name(:infos_idx), do: "infos.idx"
  defp file_name(name), do: "#{name}.bin"

  @doc """
  Writes the rows, the ids and the search of an index (see
  `SdmapCore.Query.Index.rows/2`) into the folder `dir`, which must exist.
  """
  @spec write(Path.t(), [{term(), term()}], tuple(), {binary(), tuple(), tuple()}) ::
          :ok | {:error, File.posix()}
  def write(dir, rows, ids, {blob, starts, infos}) do
    rows =
      rows
      |> Enum.map(fn {key, value} -> {encode(key), encode({key, value})} end)
      |> Enum.sort_by(&elem(&1, 0))

    encoded_infos = infos |> Tuple.to_list() |> Enum.map(&encode/1)

    {infos_idx, _} =
      Enum.map_reduce(encoded_infos, 0, fn info, off ->
        {<<off::64, byte_size(info)::32>>, off + byte_size(info)}
      end)

    files = [
      values: Enum.map(rows, &elem(&1, 1)),
      hash: slots(rows),
      ids: ids |> Tuple.to_list() |> Enum.map(&id_bytes/1),
      search: blob,
      starts: starts |> Tuple.to_list() |> Enum.map(&<<&1::64>>),
      infos: encoded_infos,
      infos_idx: infos_idx
    ]

    Enum.reduce_while(files, :ok, fn {name, data}, :ok ->
      case File.write(Path.join(dir, file_name(name)), data) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp encode(term), do: :erlang.term_to_binary(term, [:deterministic])

  # The hash table of the encoded rows, filled in their order.
  defp slots(rows) do
    count = slot_count(length(rows))

    {table, _offset} =
      Enum.reduce(rows, {%{}, 0}, fn {k, v}, {table, offset} ->
        slot = free(table, :erlang.phash2(k, count), count)
        entry = <<check(k)::32, offset::64, byte_size(v)::32>>
        {Map.put(table, slot, entry), offset + byte_size(v)}
      end)

    for slot <- 0..(count - 1), do: Map.get(table, slot, <<0::128>>)
  end

  defp slot_count(rows), do: Integer.pow(2, max(1, ceil(:math.log2(max(rows, 1) * 2))))

  defp free(table, slot, count),
    do: if(Map.has_key?(table, slot), do: free(table, rem(slot + 1, count), count), else: slot)

  # A second hash of an encoded key, so that a slot of another key is
  # mostly passed without reading its row.
  defp check(k), do: :erlang.phash2([k], 0x100000000)

  # Ids are 64 hexadecimal digits; anything else cannot be in a map.
  defp id_bytes(id) when byte_size(id) == @id, do: id

  @doc """
  Opens the index in `dir`. `sizes` are the sizes the files must have, by
  file name, as the store's manifest records them. Option `memory`: the
  content of the files is read into memory, so that any process may read
  the index, not only the one that opened it, without reading the files
  again.
  """
  @spec open(Path.t(), %{String.t() => non_neg_integer()}, keyword()) ::
          {:ok, t()} | {:error, String.t()}
  def open(dir, sizes, opts \\ []) do
    names = [:infos_idx | @files]

    opened =
      Enum.reduce_while(names, {:ok, %{}, %{}}, fn name, {:ok, fds, got} ->
        path = Path.join(dir, file_name(name))

        with {:ok, %File.Stat{size: size, type: :regular}} <- File.lstat(path),
             true <- Map.get(sizes, file_name(name)) == size,
             {:ok, fd} <- open_file(path, size, opts[:memory]) do
          {:cont, {:ok, Map.put(fds, name, fd), Map.put(got, name, size)}}
        else
          _ ->
            close_all(fds)
            {:halt, {:error, "#{file_name(name)} is missing or has another size"}}
        end
      end)

    with {:ok, fds, sizes} <- opened do
      if rem(sizes.hash, @slot) == 0 and power_of_two?(div(sizes.hash, @slot)) and
           rem(sizes.ids, @id) == 0 and
           rem(sizes.starts, 8) == 0 and sizes.infos_idx == div(sizes.starts, 8) * 12 do
        {:ok,
         %__MODULE__{
           dir: dir,
           fds: fds,
           sizes: sizes,
           slots: div(sizes.hash, @slot),
           ids: div(sizes.ids, @id)
         }}
      else
        close_all(fds)
        {:error, "the files of the index do not fit together"}
      end
    end
  end

  defp open_file(path, size, true) do
    case File.read(path) do
      {:ok, data} when byte_size(data) == size -> {:ok, data}
      _ -> :error
    end
  end

  defp open_file(path, _size, _memory), do: :file.open(path, [:read, :raw, :binary])

  @doc "Closes the files of the index."
  @spec close(t()) :: :ok
  def close(%__MODULE__{fds: fds}), do: close_all(fds)

  defp close_all(fds) do
    for {_name, fd} <- fds, not is_binary(fd), do: :file.close(fd)
    :ok
  end

  @doc "The value of the row `key`, or `default`."
  @spec lookup(t(), term(), term()) :: term()
  def lookup(files, key, default) do
    k = encode(key)
    probe(files, key, :erlang.phash2(k, files.slots), check(k), files.slots, default)
  end

  # The value of the row at `offset` if it is the row of `key`.
  defp row(files, key, offset, size) do
    case files |> read(:values, offset, size) |> decode() do
      {^key, value} ->
        if valid?(key, value), do: {:ok, value}, else: invalid("a row of another form")

      {_other, _value} ->
        :other

      _ ->
        invalid("a row of another form")
    end
  end

  defp power_of_two?(n), do: n >= 2 and Bitwise.band(n, n - 1) == 0

  # Linear probing from `slot`, over at most `left` slots: an empty slot
  # ends it; a slot with the key's check is read, and holds the key or not.
  defp probe(_files, _key, _slot, _check, 0, default), do: default

  defp probe(files, key, slot, check, left, default) do
    case read(files, :hash, slot * @slot, @slot) do
      <<_::32, _::64, 0::32>> ->
        default

      <<^check::32, offset::64, size::32>> ->
        case row(files, key, offset, size) do
          {:ok, value} -> value
          :other -> probe(files, key, rem(slot + 1, files.slots), check, left - 1, default)
        end

      <<_::32, offset::64, size::32>> ->
        if offset + size > files.sizes.values, do: invalid("a slot past the end of the rows")
        probe(files, key, rem(slot + 1, files.slots), check, left - 1, default)
    end
  end

  @doc "The number of elements."
  @spec id_count(t()) :: non_neg_integer()
  def id_count(files), do: files.ids

  @doc "The id at position `i` of the sorted ids."
  @spec id_at(t(), non_neg_integer()) :: String.t()
  def id_at(files, i), do: read(files, :ids, i * @id, @id)

  @doc "All ids, sorted."
  @spec ids(t()) :: [String.t()]
  def ids(files) do
    for <<id::binary-size(@id) <- read(files, :ids, 0, files.sizes.ids)>>, do: id
  end

  @doc "The search binary, the offsets where each element's part starts, and the number of elements."
  @spec search(t()) :: {binary(), tuple()}
  def search(files) do
    blob = read(files, :search, 0, files.sizes.search)
    starts = for <<s::64 <- read(files, :starts, 0, files.sizes.starts)>>, do: s
    {blob, List.to_tuple(starts)}
  end

  @doc "The search info of element `i` of the search."
  @spec info(t(), non_neg_integer()) :: tuple()
  def info(files, i) do
    <<off::64, size::32>> = read(files, :infos_idx, i * 12, 12)

    case decode(read(files, :infos, off, size)) do
      {id, key, type, lk, ln} = info
      when is_binary(id) and is_binary(key) and is_binary(type) and is_binary(lk) and
             is_binary(ln) ->
        info

      _ ->
        invalid("a search entry of another form")
    end
  end

  @doc "The number of elements in the search."
  @spec info_count(t()) :: non_neg_integer()
  def info_count(files), do: div(files.sizes.starts, 8)

  defp read(files, name, offset, size) do
    if offset + size > Map.fetch!(files.sizes, name), do: invalid("an offset past the end")

    case Map.fetch!(files.fds, name) do
      data when is_binary(data) ->
        binary_part(data, offset, size)

      fd ->
        case :file.pread(fd, offset, size) do
          {:ok, data} when byte_size(data) == size -> data
          _ -> invalid("cannot read #{file_name(name)}")
        end
    end
  end

  defp decode(data) do
    :erlang.binary_to_term(data, [:safe])
  rescue
    ArgumentError -> invalid("a term that cannot be decoded")
  end

  defp invalid(why),
    do: raise(Invalid, message: "the query index in the cache is damaged: #{why}")

  # The form of the value of each kind of row (see SdmapCore.Query.Index).
  defp valid?({kind, _id}, value) when kind in [:e, :brief], do: element?(value)

  defp valid?({kind, _id}, value)
       when kind in [:out, :in, :calls, :uses, :steps, :offered, :intercepted],
       do: is_list(value) and Enum.all?(value, &link?/1)

  defp valid?({:ref, _kind, _value}, value), do: ids?(value)
  defp valid?({:reaches, _from, _to}, value), do: ids?(value)
  defp valid?({:certain, _from, _to}, value), do: ids?(value)

  defp valid?({:object, _from, _to}, {object, held}) when is_map(held) do
    (object == nil or object?(object)) and
      Enum.all?(held, fn {link, holds} -> match?({_, _}, link) and holds in [:yes, :no] end)
  end

  defp valid?({:object, _from, _to}, value), do: object?(value)

  defp valid?({kind, _id}, value)
       when kind in [:overriders, :contract, :places, :represented, :reaching],
       do: ids?(value)

  defp valid?({:going_on, _id}, value),
    do: match?({n, h} when is_integer(n) and is_boolean(h), value)

  defp valid?(:intercepts, value), do: is_boolean(value)
  defp valid?(:containers, value), do: is_map(value)
  defp valid?(:homes, value), do: ids?(value)
  defp valid?({:exposed, _id}, value), do: is_boolean(value)
  defp valid?({:shadow, _id}, value), do: is_binary(value)
  defp valid?(:entry_links, value), do: is_list(value) and Enum.all?(value, &link?/1)

  defp valid?(:entries, value), do: is_list(value) and Enum.all?(value, &entry?/1)

  defp valid?(_key, _value), do: false

  defp object?(value), do: value in [:inside, :outside, :mixed, :unclear]

  defp entry?({id, ids, type, technology, exported}),
    do:
      is_binary(id) and ids?(ids) and is_binary(type) and
        (is_nil(technology) or is_binary(technology)) and is_boolean(exported)

  defp entry?(_value), do: false

  defp ids?(value), do: is_list(value) and Enum.all?(value, &is_binary/1)

  defp element?(%Element{} = e),
    do:
      is_binary(e.id) and is_binary(e.type) and is_binary(e.key) and is_binary(e.name) and
        is_binary(e.source) and (is_nil(e.parent) or is_binary(e.parent)) and
        is_list(e.layers) and is_map(e.attributes)

  defp element?(_value), do: false

  defp link?(%Link{} = l),
    do: is_binary(l.type) and is_binary(l.from) and is_binary(l.to) and is_map(l.attributes)

  defp link?(_value), do: false
end
