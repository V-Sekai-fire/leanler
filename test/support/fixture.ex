defmodule Leanler.Fixture do
  @moduledoc false
  # Builds test/fixture once per run, in both modes, and gives the tests a caller for each.
  # A caller is `fn function, args -> {:ok, v} | {:error, r} end`, so the same property can run
  # against the NIF, the C node, or a planted wrong implementation.

  alias Leanler.{Build, Config}

  @exports [
    add: [symbol: "fixture_add", args: [:u64, :u64], returns: :u64],
    greet: [symbol: "fixture_greet", args: [:string], returns: :string],
    even: [symbol: "fixture_even", args: [:u64], returns: :bool],
    double: [symbol: "fixture_double", args: [:nat], returns: :nat],
    flip: [symbol: "fixture_flip", args: [:bool], returns: :bool],
    echo: [symbol: "fixture_echo", args: [:binary], returns: :binary],
    reverse: [symbol: "fixture_reverse", args: [:binary], returns: :binary],
    concat: [symbol: "fixture_concat", args: [:binary, :binary], returns: :binary],
    take: [symbol: "fixture_take", args: [:u64, :binary], returns: {:except, :binary}],
    decode_utf8: [symbol: "fixture_decode_utf8", args: [:binary], returns: {:except, :string}]
  ]

  @node_name :leanler_fixture_node

  def exports, do: @exports

  def config(mode) do
    {:ok, config} =
      Config.parse(
        mode: mode,
        module: Leanler.Fixture.Native,
        lake_dir: Path.expand("../fixture", __DIR__),
        package: "fixture",
        modules: ["Fixture"],
        exports: @exports
      )

    config
  end

  @doc "Builds and starts both modes. Returns `:ok`; a failure stops the run with its reason."
  def start do
    root = Path.join(Mix.Project.build_path(), "fixture")

    {:ok, _} = ensure_distributed()
    nif_priv = build(:nif, root)
    cnode_priv = build(:cnode, root)

    {_, _} = Code.eval_string(nif_module_source(Leanler.Fixture.Native, Path.join(nif_priv, "leanler_fixture"), @exports))

    exe = Path.join(cnode_priv, Build.cnode_basename(:fixture))
    {:ok, _pid} = Leanler.CNode.start_link(exe, name: @node_name)
    :ok
  end

  @doc "Source of a module that loads the NIF at `library` and has a stub for every export."
  def nif_module_source(module, library, exports) do
    stubs =
      Enum.map_join(exports, "\n", fn {name, spec} ->
        params = spec |> Keyword.fetch!(:args) |> Enum.map_join(", ", fn _ -> "_" end)
        "  def #{name}(#{params}), do: :erlang.nif_error(:not_loaded)"
      end)

    """
    defmodule #{inspect(module)} do
      @on_load :load
      def load, do: :erlang.load_nif(~c"#{library}", 0)
    #{stubs}
    end
    """
  end

  defp build(mode, root) do
    priv = Path.join([root, "priv", Atom.to_string(mode)])
    File.mkdir_p!(priv)

    {:ok, _} =
      Build.run(config(mode),
        app: :fixture,
        build_path: Path.join(root, "work_#{mode}"),
        priv: priv,
        log: fn _ -> :ok end
      )

    priv
  end

  defp ensure_distributed do
    if Node.alive?(), do: {:ok, node()}, else: Node.start(:leanler_props, :shortnames)
  end

  @doc "Calls the NIF build."
  def nif(function, args), do: apply(Leanler.Fixture.Native, function, args)

  @doc "Calls the C node build."
  def cnode(function, args), do: Leanler.CNode.call(@node_name, function, args)

  @doc "Both real callers by name, for tests that run on each."
  def callers, do: [nif: &nif/2, cnode: &cnode/2]
end
