local convert = require("pinin/romaji_convert")

local M = {}

local VOWEL_KANA = {
    ["あ"] = "a",
    ["い"] = "i",
    ["う"] = "u",
    ["え"] = "e",
    ["お"] = "o",
}

local function is_vowel_only(kana)
    return VOWEL_KANA[kana] ~= nil
end

local function group(tokens)
    local groups = {}
    local index = 1

    while index <= #tokens do
        local token = tokens[index]

        if (token.kana == "っ" or token.kana == "ん") and #groups > 0 then
            groups[#groups].text = groups[#groups].text .. token.text
            index = index + 1
        elseif is_vowel_only(token.kana) then
            local run = { token }
            local after = index + 1

            while after <= #tokens and is_vowel_only(tokens[after].kana) do
                run[#run + 1] = tokens[after]
                after = after + 1
            end

            local same_vowel = true

            for i = 2, #run do
                if VOWEL_KANA[run[i].kana] ~= VOWEL_KANA[run[1].kana] then
                    same_vowel = false
                    break
                end
            end

            if #groups > 0 and not (#run > 1 and same_vowel) then
                for _, item in ipairs(run) do
                    groups[#groups].text = groups[#groups].text .. item.text
                end
            else
                local text = {}
                for _, item in ipairs(run) do
                    text[#text + 1] = item.text
                end
                groups[#groups + 1] = { text = table.concat(text) }
            end

            index = after
        else
            groups[#groups + 1] = { text = token.text }
            index = index + 1
        end
    end

    return groups
end

function M.format(env, text)
    local groups = group(convert.tokens(env, text))
    local chunks = {}

    for _, grp in ipairs(groups) do
        chunks[#chunks + 1] = grp.text
    end

    return table.concat(chunks, env.delimiter)
end

return M
