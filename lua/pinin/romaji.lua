local M = {}

local MAX_ROMAJI_LENGTH = 4

local VOWEL_KANA = {
    ["あ"] = "a",
    ["い"] = "i",
    ["う"] = "u",
    ["え"] = "e",
    ["お"] = "o",
}

local SMALL_KANA = {
    ["ぁ"] = true,
    ["ぃ"] = true,
    ["ぅ"] = true,
    ["ぇ"] = true,
    ["ぉ"] = true,
    ["ゃ"] = true,
    ["ゅ"] = true,
    ["ょ"] = true,
    ["ゎ"] = true,
}

local function kana_chars(text)
    local chars = {}
    for _, code in utf8.codes(text) do
        chars[#chars + 1] = utf8.char(code)
    end
    return chars
end

function M.is_mora(kana)
    local chars = kana_chars(kana)

    if #chars == 1 then
        return true
    end

    if #chars == 2 and SMALL_KANA[chars[2]] then
        return true
    end

    return false
end

local is_mora = M.is_mora

function M.tokenize(text, lookup)
    local tokens = {}
    local index = 1
    local length = #text
    local lower = text:lower()

    while index <= length do
        local matched = false
        local current = lower:sub(index, index)
        local following = lower:sub(index + 1, index + 1)

        if current == following
            and current ~= "n"
            and current:match("[bcdfghjklmpqrstvz]") then
            tokens[#tokens + 1] = {
                text = text:sub(index, index),
                kana = "っ",
            }
            index = index + 1
            matched = true
        end

        for size = math.min(MAX_ROMAJI_LENGTH, length - index + 1), 1, -1 do
            if matched then
                break
            end
            local chunk = lower:sub(index, index + size - 1)
            local kana = lookup(chunk)

            if kana and is_mora(kana) then
                tokens[#tokens + 1] = {
                    text = text:sub(index, index + size - 1),
                    kana = kana,
                }
                index = index + size
                matched = true
                break
            end
        end

        if not matched then
            local char = text:sub(index, index)

            if char == "'" or char:match("%s") then
                index = index + 1
            else
                tokens[#tokens + 1] = {
                    text = char,
                    kana = "",
                }
                index = index + 1
            end
        end
    end

    return tokens
end

local function is_vowel_only(kana)
    return VOWEL_KANA[kana] ~= nil
end

function M.group(tokens)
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

            if #run == 1 and #groups > 0 then
                groups[#groups].text = groups[#groups].text .. token.text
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

function M.format(text, lookup, delimiter)
    local groups = M.group(M.tokenize(text, lookup))
    local chunks = {}

    for _, group in ipairs(groups) do
        chunks[#chunks + 1] = group.text
    end

    return table.concat(chunks, delimiter or " ")
end

return M
