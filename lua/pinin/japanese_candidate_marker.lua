local ROMAJI = require("pinin/romaji")

local MARK = "、"

local Top = {}

local function lookup(env, chunk)
    local cached = env.cache[chunk]
    if cached ~= nil then
        return cached or nil
    end

    local ok, xlation = pcall(function()
        local pseudo_seg = Segment(0, #chunk)
        pseudo_seg.tags = Set { "kagiroi" }
        return env.romaji:query(chunk, pseudo_seg)
    end)

    if not ok or not xlation then
        env.cache[chunk] = false
        return nil
    end

    local next_cand, iter = xlation:iter()
    while true do
        local cand = next_cand(iter)
        if not cand then
            break
        end
        if cand._end == #chunk then
            env.cache[chunk] = cand.text
            return cand.text
        end
    end

    env.cache[chunk] = false
    return nil
end

function Top.init(env)
    local delimiter = env.engine.schema.config:get_string("speller/delimiter")
    env.delimiter = delimiter and delimiter:sub(1, 1) ~= "" and delimiter:sub(1, 1) or " "
    env.cache = {}
    local ok, xlator = pcall(function()
        return Component.Translator(env.engine, Schema("kagiroi_romaji"), "translator", "script_translator")
    end)
    env.romaji = ok and xlator or nil
end

function Top.func(input, env)
    local context = env and env.engine and env.engine.context
    local context_input = context and context.input or ""

    for cand in input:iter() do
        if cand.type == "kagiroi" and cand.start ~= nil and cand._end ~= nil then
            local preedit = context_input:sub(cand.start + 1, cand._end)

            if preedit ~= "" and preedit:sub(-#MARK) ~= MARK then
                local genuine = cand:get_genuine()
                local target = genuine or cand

                if env.romaji then
                    target.preedit = ROMAJI.format(preedit, function(chunk)
                        return lookup(env, chunk)
                    end, env.delimiter) .. MARK
                else
                    target.preedit = preedit .. MARK
                end
            end
        end

        yield(cand)
    end
end

return {
    init = Top.init,
    func = Top.func,
}
