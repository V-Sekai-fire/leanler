# Leanler

Call Lean 4 from Elixir as an OTP NIF or a C node. You write no C.

Mark a Lean function `@[export c_symbol]`, list it in `mix.exs`, and `mix compile` does the rest.
Leanler is modelled on [thanos/mojoler](https://github.com/thanos/mojoler), which does this for
Mojo: a Mix compiler builds the native library, and an Elixir call runs the body in the other
language. Leanler keeps that shape for Lean 4 and adds a C node mode beside the NIF. It shares no
code with mojoler; the design, the compiler-in-`mix.exs` approach and the "no hand-written C
layer" goal are theirs. Thank you to thanos for the idea.

## Use

```lean
@[export persona_ask_json]
def ask (request : String) : String := ...
```

```elixir
# mix.exs
def project do
  [
    app: :persona,
    compilers: [:leanler] ++ Mix.compilers(),
    deps: [{:leanler, github: "V-Sekai-fire/leanler"}],
    leanler: [
      mode: :nif,                       # or :cnode
      module: Persona.Native,
      package: "persona",               # the Lake package
      modules: ["Persona.Guest"],       # the modules that hold the exports
      exports: [
        ask: [symbol: "persona_ask_json", args: [:string], returns: :string]
      ]
    ]
  ]
end

# lib/persona/native.ex
defmodule Persona.Native do
  use Leanler
end
```

```elixir
iex> Persona.Native.ask("")
{:ok, ~s({"goal":"delivered","plan":["recharge",...],"reached":true})}
iex> Persona.Native.ask(:not_a_binary)
{:error, :badarg}
```

A call returns `{:ok, value}` or `{:error, reason}`. Nothing raises into the VM.

Raw bytes, such as FoundationDB tuple keys, are `:binary`, a Lean `ByteArray`. A function that
can fail returns `Except String _`:

```lean
@[export kernel_run]
def run (goal : ByteArray) : Except String ByteArray := ...  -- .error "fuel_exhausted", ...
```

```elixir
exports: [
  run: [symbol: "kernel_run", args: [:binary], returns: {:except, :binary}]
]

iex> Solver.Native.run(<<0x02, "space", 0x00, 0xFF>>)
{:ok, <<0x15, 0x01>>}
iex> Solver.Native.run(looping_goal)
{:error, "fuel_exhausted"}
iex> Solver.Native.run(~c"not a binary")
{:error, :badarg}
```

## Types

| Leanler   | Elixir                          | Lean       |
| --------- | ------------------------------- | ---------- |
| `:string` | binary                          | `String`   |
| `:binary` | binary, any bytes               | `ByteArray`|
| `:nat`    | integer, `0..2^64-1`            | `Nat`      |
| `:u64`    | integer, `0..2^64-1`            | `UInt64`   |
| `:bool`   | `true` / `false`                | `Bool`     |

A `Nat` result of 2^63 or more is `{:error, :nat_too_large}`. A `UInt64` wraps as it does in Lean.

Use `:binary` for bytes that may not be UTF-8: 0x00, 0xFF and invalid UTF-8 cross exactly. A
`:string` argument is decoded by Lean, which replaces invalid UTF-8 with U+FFFD. The C node carries a `:binary`
as an `ei` binary (`ERL_BINARY_EXT`) both ways, never as a string. A bitstring that is not a whole
number of bytes, a charlist or an iolist is `{:error, :badarg}`.

A result, and only a result, may also be fallible:

| Leanler              | Lean                      | Elixir                                  |
| -------------------- | ------------------------- | --------------------------------------- |
| `{:except, :binary}` | `Except String ByteArray` | `{:ok, binary}` or `{:error, message}`  |
| `{:except, :string}` | `Except String String`    | `{:ok, binary}` or `{:error, message}`  |

The `message` is Lean's `String`, as a binary (`"fuel_exhausted"`). Leanler's own refusals
(`:badarg`, `:nat_too_large`, `:noproc`) stay atoms, so a pattern can tell them apart. Messages are
not made atoms, because atoms are never collected.

## NIF or C node

|                  | `:nif`                              | `:cnode`                                   |
| ---------------- | ----------------------------------- | ------------------------------------------ |
| Runs in          | the VM, on the dirty CPU schedulers | its own OS process, joined through `ei`    |
| A Lean crash     | takes the VM down                   | costs one process; the supervisor restarts it |
| A Lean `panic!`  | prints, returns a default value     | stops the process; the caller gets `{:error, :noproc}` |
| Start            | loads with the module               | `children = [Persona.Native]`              |
| Needs            | nothing                             | a distributed VM (`--sname`)               |
| Artifact         | `priv/leanler_<app>.so`             | `priv/leanler_<app>_cnode`                 |

The C node exits when its stdin closes, so killing the owner leaves no stray process. Choose
`:cnode` for planners that run on untrusted input, deep recursion, or large memory.

## What `mix compile` does

1. `lake build +Module` for each module you name.
2. Follows the `initialize_*` calls in the C that Lean emitted (`.lake/build/ir/**/*.c`) to get
   the exact import closure, across Lake packages and path dependencies. It does not use Lake's
   static archives, because a `lean_lib` archives only its own globs.
3. Compiles that C, plus a generated shim, with the toolchain from the project's
   `lean-toolchain`.
4. Links against `libInit`, `libleanrt`, `libuv`, `libgmp`, and `libStd`/`libLean` when the
   closure reaches them. A published product is replaced by rename, so a failed build keeps the
   old one.

A build is skipped when no emitted C changed. `mix leanler.gen` prints the shim for review.

Requires elan (`lake` and `lean` on `PATH`), a C compiler, Elixir 1.18+, and OTP with
`erl_interface` for `:cnode`.

## Limits

- In a NIF, Lean `panic!` prints and continues with a default value. In a C node it stops the
  process (`lean_set_exit_on_panic`), so a panic is never sent back as `{:ok, _}`. A stack
  overflow or out-of-memory inside Lean is a process crash, which is why `:cnode` exists.
- A C node call carries its arguments in one distribution message. The VM stops with "Absurdly
  large distribution output data buffer" at 2 GiB, and `ei` reads a binary's size as an `int`,
  so keep one call well below 2 GiB. Measured on Linux x86-64, `echo` of a 1 GiB binary took
  7 s in a NIF and 9 s in a C node; 512 MiB took under 3 s in each. `Leanler.CNode.call/4`
  times out after 30 s by default.
- Lean runs with the runtime module initialised, not the full `lean_initialize`. Code that
  needs the elaborator (`Lean.Environment`, `Lean.Elab`) is not supported.
- Verified on macOS arm64 and Linux arm64 (Lean 4.34.1, OTP 29). On Linux a NIF links the
  toolchain's shared `libleanshared`, because the static Lean runtime is not position independent,
  so it needs the toolchain it was built with at run time. A Linux C node links statically.
- A NIF bundles the Lean runtime in the `.so` (13 MB for the persona); a C node is 100 MB when
  `libLean` is reachable.

## Test

```
mix test              # 92 tests: 4 doctests, 29 properties, 59 examples
mix dialyzer          # types (dialyxir); runs clean
nix run github:samrose/beam-action -- ci/steps.yml   # the same steps CI runs
LEANLER_REGOLD=1 mix test test/golden_test.exs   # rewrite golden files; read the diff first
```

The suite builds `test/fixture` (a small Lake project) once, in both modes, and runs everything
against the real NIF and the real C node.

| Kind | File | What it pins |
| ---- | ---- | ------------ |
| **Golden** | `test/golden_test.exs`, `test/golden/` | The generated NIF and C node shims for a fixed config, byte for byte. A table of 51 calls with exact answers, run against both builds. |
| **Binary** | `test/binary_test.exs` | On both builds: the empty binary, all 256 byte values, invalid UTF-8 and 1 MB round-trip exactly; a non-binary is `{:error, :badarg}`; a fallible result is `{:ok, _}` or `{:error, message}`. `test/e2e_test.exs` adds that a Lean panic stops only its C node, and its supervisor restarts it. |
| **Invariant** | `test/invariant_test.exs` | [StreamData](https://hex.pm/packages/stream_data) properties, on both builds: `UInt64` wraps, `greet` returns the input byte for byte (valid UTF-8, NUL, 4-byte code points), a `ByteArray` crosses byte for byte both ways and Lean reads every byte, a fallible result is exact or names its error, `Nat` doubles exactly or says `:nat_too_large` at 2^63, a bad argument is `{:error, :badarg}` and does not poison the next call, and the NIF and C node agree. On the generator: every export is bound, braces balance, output is deterministic and never raises into the VM, name mangling is C-safe and injective, `Config.parse` never raises. |
| **Control** | `test/control_test.exs` | The checks can fail. The reference passes every invariant. Each invariant has a planted wrong implementation and must catch it. The generators must reach 0, 2^64-1, multi-byte text, NUL, 0xFF, all 256 byte values and invalid UTF-8. A changed golden expectation, a wrong implementation and a one-character change to a shim are each reported. |

Changing the Lean fixture's `greet` or the generator's scheduler flag turns the golden and
invariant tests red, and reverting turns them green.

## Licence

MIT.
