-- kagiroi_translator.lua
-- main translator of kagiroi
-- license: GPLv3
-- version: 0.2.1
-- author: kuroame
local kagiroi = require("kagiroi/kagiroi")
local long_vowel = require("pinin/long_vowel")
local romaji = require("pinin/romaji")

local Top = {}
local viterbi = require("kagiroi/kagiroi_viterbi")
-- The current Kagiroi romaji dictionary has no spellings longer than four letters.
local MAX_ROMAJI_SPELLING_LENGTH = 4

local function query_romanization(spelling, env)
    local cached = env.romaji_cache[spelling]
    if cached ~= nil then
        return cached or nil
    end

    local pseudo_seg = Segment(0, #spelling)
    pseudo_seg.tags = Set {"kagiroi"}
    local xlation = env.romaji_xlator:query(spelling, pseudo_seg)
    if xlation then
        local next_cand, iter = xlation:iter()
        while true do
            local cand = next_cand(iter)
            if not cand then
                break
            end
            if cand._end == #spelling and romaji.is_mora(cand.text) then
                env.romaji_cache[spelling] = cand.text
                return cand.text
            end
        end
    end

    env.romaji_cache[spelling] = false
    return nil
end

local function romaji_to_hiragana(input, env)
    local spelling = string.lower(input)
    if not string.match(spelling, "^[a-z']+$") then
        return nil
    end

    local output = {}
    local index = 1
    while index <= #spelling do
        local current = spelling:sub(index, index)
        local following = spelling:sub(index + 1, index + 1)

        if current == "'" then
            return nil
        elseif current == "n" then
            if following == "'" then
                output[#output + 1] = "ん"
                index = index + 2
            elseif following == "" or not string.match(following, "[aeiouy]") then
                output[#output + 1] = "ん"
                index = index + 1
            else
                local matched = false
                for length = math.min(#spelling - index + 1, MAX_ROMAJI_SPELLING_LENGTH), 1, -1 do
                    local kana = query_romanization(spelling:sub(index, index + length - 1), env)
                    if kana then
                        output[#output + 1] = kana
                        index = index + length
                        matched = true
                        break
                    end
                end
                if not matched then
                    return nil
                end
            end
        elseif current == following and current == "v" then
            local kana = query_romanization("vv", env)
            if not kana then
                return nil
            end
            output[#output + 1] = kana
            index = index + 2
        elseif current == following
            and string.match(current, "[bcdfghjklmpqrstvwxyz]")
            and current ~= "y"
            and current ~= "w" then
            output[#output + 1] = "っ"
            index = index + 1
        else
            local matched = false
            for length = math.min(#spelling - index + 1, MAX_ROMAJI_SPELLING_LENGTH), 1, -1 do
                local kana = query_romanization(spelling:sub(index, index + length - 1), env)
                if kana then
                    output[#output + 1] = kana
                    index = index + length
                    matched = true
                    break
                end
            end
            if not matched then
                return nil
            end
        end
    end

    return table.concat(output)
end

local function user_commit_count(env, reading, text)
    if not reading or reading == "" then
        return 0
    end
    env.mem:user_lookup(reading .. " 	", true)
    local next_entry, iter = env.mem:iter_user()
    local count = 0
    while true do
        local entry = next_entry(iter)
        if not entry then
            break
        end
        local surface = string.match(entry.text, "^(.-)|%-?%d+ %-?%d+$") or entry.text
        if surface == text then
            count = math.max(count, entry.commit_count or 0)
        end
    end
    return count
end

local function yield_candidate(candidate, env)
    if env.romaji_input then
        candidate.quality = env.romaji_quality
    end
    if env.romaji_seen then
        if env.romaji_seen[candidate.text] then
            return
        end
        env.romaji_seen[candidate.text] = true
    end
    if env.buffered then
        env.buffered[#env.buffered + 1] = {
            candidate = candidate,
            index = #env.buffered + 1,
            reading = env.current_reading,
        }
        return
    end
    yield(candidate)
end

-- build rime candidates
local function make_kana_candidate(seg, text, reading, env)
    local entry = DictEntry()
    entry.preedit = ""
    entry.text = text .. "|1920 1920"
    entry.custom_code = kagiroi.append_trailing_space(reading)
    local phrase = Phrase(env.mem, "kagiroi_lex", seg.start, seg._end, entry):toCandidate()
    return ShadowCandidate(phrase, "kagiroi", text, "")
end

local function lex2cand(seg, lex, env, comment)
    local dest_hiragana_str = lex.surface
    local preedit = ""
    local start = seg.start
    local _end = seg.start + #dest_hiragana_str
    if env.romaji_input then
        _end = seg._end
    end
    local new_entry = DictEntry()
    new_entry.preedit = preedit
    -- save the lex data in entry text
    new_entry.text = lex.candidate .. "|" .. lex.left_id .. " " .. lex.right_id
    -- just use hiragana str as custom code
    new_entry.custom_code = kagiroi.append_trailing_space(dest_hiragana_str)
    local new_cand = Phrase(env.mem, "kagiroi_lex", start, _end, new_entry):toCandidate()
    return ShadowCandidate(new_cand, "kagiroi", lex.candidate, comment or "")
end

function Top.init(env)
    env.romaji_input = env.engine.schema.config:get_bool("kagiroi/translator/romaji_input") or false
    if env.romaji_input then
        env.romaji_quality = env.engine.schema.config:get_double("translator/initial_quality") or 1.2
        env.romaji_xlator = Component.Translator(
            env.engine, Schema("kagiroi_romaji"), "translator", "script_translator"
        )
        env.romaji_cache = {}
    end
    env.kanji_xlator = kagiroi.Thunk(function()
            return Component.Translator(env.engine, Schema('kagiroi_kanji'), "translator", "script_translator")
    end)
    env.matrix_lookup = kagiroi.Thunk(function()
            return ReverseLookup("kagiroi_matrix")
    end)
    env.disable_user_dict_for_patterns = env.engine.schema.config:get_list(
        "kagiroi/translator/disable_user_dict_for_patterns")
    env.hira2kata_halfwidth_opencc = kagiroi.Thunk(function()
            return Opencc("kagiroi_h2kh.json")
    end)
    env.hira2kata_opencc = kagiroi.Thunk(function()
            return Opencc("kagiroi_h2k.json")
    end)
    env.mem = Memory(env.engine, Schema('kagiroi'))
    env.viterbi = viterbi.new(env)
    -- Update the user dict when our candidate is committed.
    env.mem:memorize(function(commit)
        local function save_phrase(dictentry)
            local text, left_id, right_id = string.match(dictentry.text, "(.+)|(-?%d+) (-?%d+)")
            if text and left_id and right_id then
                env.mem:update_userdict(dictentry, 1, "")
            end
            return text, left_id, right_id
        end
        local function is_gikun_delimiter(dictentry)
            if env.gikun_enable and dictentry.custom_code == env.gikun_delimiter then
                return true
            end
            return false
        end
        local gikun_yomikata = nil
        -- If the commit contains multiple entries, we consider it as a sentence
        -- and its left id is the same as the first entry, right id is the same as the last entry.
        if #commit:get() > 1 then
            local stext = ""
            local scustom_code = ""
            local sleft_id = -1
            local sright_id = -1
            for i, dictentry in ipairs(commit:get()) do
                if is_gikun_delimiter(dictentry) then
                    gikun_yomikata = kagiroi.append_trailing_space(scustom_code)
                    stext = ""
                else
                    local text, left_id, right_id = save_phrase(dictentry)
                    if not gikun_yomikata then
                        scustom_code = scustom_code .. kagiroi.trim_trailing_space(dictentry.custom_code)
                        if sleft_id == -1 and left_id then
                            sleft_id = left_id
                        end
                        if right_id then
                            sright_id = right_id
                        end
                    end
                    stext = stext .. text
                end
            end
            local sentry = DictEntry()
            sentry.text = stext .. "|" .. sleft_id .. " " .. sright_id
            sentry.custom_code = gikun_yomikata or kagiroi.append_trailing_space(scustom_code)
            env.mem:update_userdict(sentry, 1, "")
        else
            local dictentry = commit:get()[1]
            if dictentry.text then
                save_phrase(dictentry)
            end
        end
        env.viterbi:clear()
    end)
    env.delete_notifier = env.engine.context.delete_notifier:connect(function(ctx)
        env.viterbi:clear()
    end, 0)

    env.tag = env.engine.schema.config:get_string("kagiroi/tag") or ""
    env.mapping_projection = Projection(env.engine.schema.config:get_list('kagiroi/translator/input_mapping'))
    env.sentence_size = env.engine.schema.config:get_int("kagiroi/translator/sentence/size") or 2

    -- gikun support
    env.gikun_enable = env.engine.schema.config:get_bool("kagiroi/gikun/enable")
    if env.gikun_enable == nil then
        env.gikun_enable = true
    end
    env.gikun_delimiter = env.engine.schema.config:get_string("kagiroi/gikun/delimiter") or ";"
end

function Top.fini(env)
    env.mem:disconnect()
    env.pseudo_xlator = nil
    env.romaji_xlator = nil
    env.romaji_cache = nil
    env.delete_notifier:disconnect()
    env.viterbi = nil
    collectgarbage()
end

function Top.func(input, seg, env)
    if env.tag ~= "" and not seg:has_tag(env.tag) then
        return
    end
    env.mem:finish_session()
    if env.gikun_enable then
        Top.gikun(input, seg, env)
    end

    if env.romaji_input then
        local kana = romaji_to_hiragana(input, env)
        if not kana then
            return
        end
        env.romaji_seen = {}
        env.buffered = {}
        local projected = env.mapping_projection:apply(kana, true)
        Top.henkan(input, projected, seg, env)

        local long_vowel_reading, changed = long_vowel.collapse_vowels(kana)
        if changed then
            projected = env.mapping_projection:apply(long_vowel_reading, true)
            Top.henkan(input, projected, seg, env)
        end

        local buffered = env.buffered
        env.buffered = nil

        for _, item in ipairs(buffered) do
            item.commit_count = user_commit_count(env, item.reading, item.candidate.text)
        end
        table.sort(buffered, function(a, b)
            if a.commit_count ~= b.commit_count then
                return a.commit_count > b.commit_count
            end
            return a.index < b.index
        end)
        for _, item in ipairs(buffered) do
            yield(item.candidate)
        end
    else
        local projected = env.mapping_projection:apply(input, true)
        Top.henkan(input, projected, seg, env)
    end
end

function Top.henkan(input, projected, seg, env)
    local trimmed = kagiroi.trim_non_kana_trailing(projected)
    env.current_reading = trimmed
    if env.gikun_enable then
        trimmed = string.gsub(trimmed, env.gikun_delimiter .. ".*$", "")
    end
    if trimmed == "" then
        return
    end
    local katakana = env.engine.context:get_option("katakana")
    local hw_katakana = env.engine.context:get_option("hw_katakana")
    if katakana or hw_katakana then
        yield_candidate(Top.katakana(input, trimmed, seg, hw_katakana, env), env)
    end
    -- find the best n sentences matching the complete input

    env.viterbi:analyze(trimmed)
    local iter = env.viterbi:best_n()
    local sentence_size = env.sentence_size
    local sentence = iter()
    while sentence ~= nil and sentence_size > 0 do
        yield_candidate(lex2cand(seg, sentence, env), env)
        sentence = iter()
        sentence_size = sentence_size - 1
    end

    if env.romaji_input then
        yield_candidate(make_kana_candidate(seg, trimmed, trimmed, env), env)

        local katakana_text = env.hira2kata_opencc():convert(trimmed)
        if katakana_text ~= trimmed then
            yield_candidate(make_kana_candidate(seg, katakana_text, trimmed, env), env)
        end

        local kanji_iter = Top.kanji(trimmed, seg, env)
        for kanji in kanji_iter do
            if kanji.surface == trimmed then
                yield_candidate(lex2cand(seg, kanji, env), env)
            end
        end
        return
    end

    -- find the best n prefixes for partial selecting,
    --    insert some kanji candidates after high-quality candidates
    local prefix_iter = env.viterbi:best_n_prefix()
    local kanji_iter = Top.kanji(trimmed, seg, env)
    local KANJI_CANDIDATE_COST_THRESHOLD_0 = 10000
    local KANJI_CANDIDATE_COST_THRESHOLD_1 = 245546
    local kanji = kanji_iter()
    for phrase in prefix_iter do
        while kanji do
            if phrase.cost > KANJI_CANDIDATE_COST_THRESHOLD_1 then
                yield_candidate(lex2cand(seg, kanji, env), env)
                kanji = kanji_iter()
            elseif phrase.cost > KANJI_CANDIDATE_COST_THRESHOLD_0 then
                if kanji.surface == trimmed and phrase.surface ~= trimmed then
                    yield(lex2cand(seg, kanji, env))
                    kanji = kanji_iter()
                else
                    break
                end
            else
                break
            end
        end
        yield_candidate(lex2cand(seg, phrase, env), env)
    end
    while kanji do
        yield_candidate(lex2cand(seg, kanji, env), env)
        kanji = kanji_iter()
    end
end

function Top.gikun(input, seg, env)
    if env.engine.context.composition:toSegmentation():get_confirmed_position() == 0 then
        return
    end
    local delimiter_len = string.len(env.gikun_delimiter)
    if string.sub(input, 1, delimiter_len) == env.gikun_delimiter then
        local delimiter_entry = DictEntry()
        delimiter_entry.text = ""
        delimiter_entry.custom_code = env.gikun_delimiter
        local delimiter_cand =
            Phrase(env.mem, "kigun_delimiter", seg.start, seg.start + delimiter_len, delimiter_entry):toCandidate()
        delimiter_cand.quality = math.huge
        yield(ShadowCandidate(delimiter_cand, "kigun_delimiter_shadowed", "", "義訓"))
    end
end

function Top.katakana(input, trimmed, seg, is_half_width, env)
    if is_half_width then
        local katakana_halfwidth_str_trimmed = env.hira2kata_halfwidth_opencc():convert(trimmed)
        local katakana_halfwidth_str = env.hira2kata_halfwidth_opencc():convert(input)
        return long_vowel.make_userdict_candidate(
            env.mem, seg, katakana_halfwidth_str_trimmed, trimmed, "kagiroi", katakana_halfwidth_str,
            env.romaji_quality
        )
    else
        local katakana_str_trimmed = env.hira2kata_opencc():convert(trimmed)
        local katakana_str = env.hira2kata_opencc():convert(input)
        return long_vowel.make_userdict_candidate(
            env.mem, seg, katakana_str_trimmed, trimmed, "kagiroi", katakana_str, env.romaji_quality
        )
    end
end

function Top.kanji(input, seg, env)
    local query_seg = seg
    if env.romaji_input then
        query_seg = Segment(seg.start, seg.start + #input)
        query_seg.tags = Set {"kagiroi"}
    end
    local xlation = env.kanji_xlator():query(input, query_seg)
    if not xlation then
        return function() return nil end
    end
    local next, iter = xlation:iter()
    return function()
        while true do
            local cand = next(iter)
            if not cand then
                return nil
            end
            if cand.type ~= "sentence" then
                local lex = {
                    candidate = cand.text,
                    left_id = 1920,
                    right_id = 1920,
                    surface = cand.preedit
                }
                return lex
            end
        end
    end
end

return Top
