-- FName::FName(const wchar_t*) for Far Far West CL 4785 (UE 5.8.4); still one match on CL 4994.
-- This build has no separate three-argument constructor; the two-argument one
-- (always FNAME_Add) is what the game itself calls. It ignores the loader's
-- FindType argument.
function Register()
    return "40 53 48 83 EC 30 48 8B D9 48 8B C2 48 85 D2 74 ?? 44 0F B7 02 66 45 85 C0 74 ?? 45 33 C9 66 90 48 83 C0 02 41 0F B7 C8 44 0B C9 44 0F B7 00 66 45 85 C0 75 ?? 41 F7 C1 80 FF FF FF"
end

function OnMatchFound(MatchAddress)
    return MatchAddress
end
