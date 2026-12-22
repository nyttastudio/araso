// Numbers in Json (windows/common/Json.cpp, which linux/ builds too) whatever the locale: Qt and
// fcitx5 call setlocale(LC_ALL, ""), and the decimal point is a comma in de_DE. check-cross.sh runs it.
#include "../common/Json.h"

#include <clocale>
#include <cstdio>

using araso::Json;

static int failures = 0;

static void Expect(bool condition, const char *what, const char *locale) {
    if (condition) return;
    std::printf("FAILED (%s): %s\n", locale, what);
    failures++;
}

static void Numbers(const char *locale) {
    bool ok = false;
    Json model = Json::parse(R"({"settings":{"fixSlips":true},"strictThreshold":0.97,"list":[-1,0,2.5e-3,1E+2]})", &ok);
    Expect(ok, "a settings model parses", locale);
    Expect(model["settings"]["fixSlips"].asBool(), "its settings are there", locale);
    Expect(model["strictThreshold"].asNumber() == 0.97, "0.97", locale);
    Expect(model["list"][0].asInt() == -1 && model["list"][1].asInt(9) == 0, "whole numbers", locale);
    Expect(model["list"][2].asNumber() == 0.0025 && model["list"][3].asNumber() == 100, "exponents", locale);

    for (double value : {0.97, -0.5, 1.0 / 3, 1e300, 1e-300, 1234567.875}) {
        std::string text = Json(value).dump();
        Expect(text.find(',') == std::string::npos, "no comma written", locale);
        Expect(Json::parse(text).asNumber() == value, "read back as written", locale);
    }
    Expect(Json(1234567).dump() == "1234567", "no digit grouping", locale);

    for (const char *text : {"0,97", "-", ".5", "1.", "1e", "inf", "nan", "+1"}) {
        Json::parse(text, &ok);
        Expect(!ok, text, locale);
    }
}

int main() {
    Numbers("C");
    const char *comma = nullptr;
    for (const char *name : {"de_DE.UTF-8", "de_DE.utf8", "fr_FR.UTF-8"}) {
        if (std::setlocale(LC_ALL, name)) { comma = name; break; }
    }
    if (comma) {
        Expect(*std::localeconv()->decimal_point == ',', "the locale has a decimal comma", comma);
        Numbers(comma);
    } else {
        std::printf("json: no comma locale here, only C tried\n");
    }
    if (!failures) std::printf("json: ok\n");
    return failures ? 1 : 0;
}
