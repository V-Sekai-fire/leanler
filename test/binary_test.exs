defmodule Leanler.BinaryTest do
  # Raw bytes through both builds: the cases a Lean `String` cannot carry, and one large enough
  # to cross the C node's distribution buffers several times over.
  use ExUnit.Case, async: true

  alias Leanler.Generators

  @megabyte :crypto.strong_rand_bytes(1_048_576)

  for {name, caller} <- [nif: &Leanler.Fixture.nif/2, cnode: &Leanler.Fixture.cnode/2] do
    describe "#{name} build" do
      test "the empty binary round-trips" do
        assert unquote(caller).(:echo, [<<>>]) == {:ok, <<>>}
        assert unquote(caller).(:concat, [<<>>, <<>>]) == {:ok, <<>>}
      end

      test "all 256 byte values round-trip in order, and Lean sees each one" do
        every_byte = Generators.all_byte_values()
        assert unquote(caller).(:echo, [every_byte]) == {:ok, every_byte}
        assert unquote(caller).(:reverse, [every_byte]) == {:ok, :binary.list_to_bin(Enum.to_list(255..0//-1))}
      end

      test "invalid UTF-8 round-trips byte for byte" do
        for bytes <- [<<0xFF>>, <<0xC3, 0x28>>, <<0xED, 0xA0, 0x80>>, <<"wörld", 0xC3>>, <<0, 0xFF, 0, 0xFE>>] do
          refute String.valid?(bytes)
          assert unquote(caller).(:echo, [bytes]) == {:ok, bytes}
          assert unquote(caller).(:decode_utf8, [bytes]) == {:error, "invalid_utf8"}
        end
      end

      test "a 1 MB binary round-trips" do
        assert unquote(caller).(:echo, [@megabyte]) == {:ok, @megabyte}
        assert unquote(caller).(:concat, [@megabyte, <<0xFF>>]) == {:ok, @megabyte <> <<0xFF>>}
        assert unquote(caller).(:take, [1_048_576, @megabyte]) == {:ok, @megabyte}
      end

      test "a value that is not a binary is refused" do
        for bad <- [~c"bytes", :bytes, 7, <<1::3>>, ["io", "list"], {<<0>>}] do
          assert unquote(caller).(:echo, [bad]) == {:error, :badarg}
          assert unquote(caller).(:take, [0, bad]) == {:error, :badarg}
        end
      end

      test "a fallible result is {:ok, value} or {:error, message}" do
        assert unquote(caller).(:take, [1, <<0xFF, 0>>]) == {:ok, <<0xFF>>}
        assert unquote(caller).(:take, [3, <<0xFF, 0>>]) == {:error, "out_of_range"}
        assert unquote(caller).(:decode_utf8, ["wörld"]) == {:ok, "wörld"}
      end
    end
  end
end
