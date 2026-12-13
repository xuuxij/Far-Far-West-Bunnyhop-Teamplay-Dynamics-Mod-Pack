-- StaticConstructObject_Internal for Far Far West CL 4785 (UE 5.8.4); still one match on CL 4994.
function Register()
    return "4C 8B DC 55 53 49 8D AB ?? ?? ?? ?? 48 81 EC ?? ?? ?? ?? 48 8B 05 ?? ?? ?? ?? 48 33 C4 48 89 85 ?? ?? ?? ?? 8B 41 70 33 DB 49 89 73 10 48 8D 71 28 49 89 7B 18 48 8B F9 4D 89 63 20 44 8B 61 18"
end

function OnMatchFound(MatchAddress)
    return MatchAddress
end
