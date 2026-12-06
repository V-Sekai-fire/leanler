namespace Fixture

@[export fixture_add]
def add (a b : UInt64) : UInt64 := a + b

@[export fixture_greet]
def greet (s : String) : String := "hello, " ++ s

@[export fixture_even]
def even (n : UInt64) : Bool := n % 2 == 0

@[export fixture_double]
def double (n : Nat) : Nat := n * 2

@[export fixture_flip]
def flip (b : Bool) : Bool := !b

@[export fixture_echo]
def echo (bytes : ByteArray) : ByteArray := bytes

@[export fixture_reverse]
def reverse (bytes : ByteArray) : ByteArray := ⟨bytes.data.reverse⟩

@[export fixture_concat]
def concat (first second : ByteArray) : ByteArray := first ++ second

@[export fixture_take]
def take (count : UInt64) (bytes : ByteArray) : Except String ByteArray :=
  if count.toNat ≤ bytes.size then .ok (bytes.extract 0 count.toNat) else .error "out_of_range"

@[export fixture_decode_utf8]
def decodeUtf8 (bytes : ByteArray) : Except String String :=
  match String.fromUTF8? bytes with
  | some text => .ok text
  | none => .error "invalid_utf8"

-- Bound only by the C node panic test: the shared fixture node must survive the suite.
@[export fixture_panics]
def panics (bytes : ByteArray) : ByteArray := panic! s!"fixture panic after {bytes.size} bytes"

end Fixture
