-- ProcessLocalScriptFunction for Far Far West CL 4785 (UE 5.8.4); still one match on CL 4994.
-- In this build the bytecode step is no longer inlined into the interpreter
-- loop, so the pre-patch pattern does not match.
function Register()
    return "48 89 5C 24 08 55 56 57 48 83 EC 70 48 8B 05 ?? ?? ?? ?? 48 33 C4 48 89 44 24 60 48 8B 6A 10 48 8D BA A1 00 00 00 48 8B 42 20 49 8B F0 48 8B DA 80 38 04"
end

function OnMatchFound(MatchAddress)
    return MatchAddress
end
