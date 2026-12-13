-- IConsoleManager::Singleton for Far Far West CL 4785 (UE 5.8.4); still one match on CL 4994.
-- The built-in scan finds several candidates on this build. Anchor on the integer
-- console-variable constructor, follow its call to IConsoleManager::Get(), then
-- read which global Get() loads.
function Register()
    return "4C 8B F1 E8 ?? ?? ?? ?? 4C 8B 8C 24 80 00 00 00 48 8B D6 44 8B 07 48 8B C8 89 5C 24 20 4C 8B 10 41 FF 52 18"
end

function OnMatchFound(MatchAddress)
    local get = MatchAddress + 8 + DerefToInt32(MatchAddress + 4)
    -- Get(): sub rsp,28h (4 bytes) ; mov rax,[rip+disp32] (7 bytes)
    return get + 11 + DerefToInt32(get + 7)
end
