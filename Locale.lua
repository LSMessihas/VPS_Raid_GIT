-- Modified by Messihas and Momon for VPS Raid on 2026-11-30; see CHANGES.md. Upstream: OASIS 0.6.715.
-- VPS Raid language selection (English and Spanish).
local ADDON, ns = ...

local EN = {}
ns.LOCALE_EN = EN
ns.LOCALES = { en = EN, es = {} }
ns.LANGS = {
    { key = "en", name = "English", flag = "gb", client = { enUS = true, enGB = true } },
    { key = "es", name = "Espa\195\177ol", flag = "es", client = { esES = true, esMX = true } },
}
ns.langByKey = {}
for _, l in ipairs(ns.LANGS) do ns.langByKey[l.key] = l end

function ns.ClientLang()
    local locale = GetLocale and GetLocale() or "enUS"
    for _, l in ipairs(ns.LANGS) do if l.client[locale] then return l.key end end
    return "en"
end
ns.lang = ns.ClientLang()

local loadSpanish
function ns.LangFile(lang, load)
    if lang == "es" then loadSpanish = load end
end

function ns.EnsureLang(lang)
    if lang == "en" then return true end
    if lang ~= "es" then return false end
    if not loadSpanish then return true end
    local ok, err = pcall(loadSpanish)
    if ok then loadSpanish = nil else ns.langMissing = tostring(err) end
    return ok
end

function ns.PrepareLang()
    ns.EnsureLang("es")
    ns.RelabelAll()
end

-- Texts read while a file loads (tables with labels) would otherwise stay forever
-- in the client language: the user's language is only known at ADDON_LOADED. fn runs immediately and again after
-- each setting or switching of the language.
local relabel = {}
function ns.Relabel(fn)
    relabel[#relabel + 1] = fn
    fn()
end
function ns.RelabelAll()
    for _, fn in ipairs(relabel) do pcall(fn) end
end

ns.L = setmetatable({}, {
    __index = function(_, key)
        local lang = ns.lang
        if lang ~= "en" then
            local t = ns.LOCALES[lang]
            local v = t and t[key]
            if v then return v end
        end
        return EN[key] or key
    end,
})
