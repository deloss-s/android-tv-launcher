package com.gathin.tvhome.manager;

import org.json.JSONException;
import org.json.JSONObject;

/** A look for the launcher: assets/themes/&lt;id&gt;/ with config.json and wallpaper.jpg. */
final class Theme {
    static final String STOCK_HOME = "stock_home_redirect";

    /** Keys that belong to this TV or its owner's choices, not to the look: a new theme keeps them. */
    private static final String[] KEPT = {STOCK_HOME, "key_filter", "settings_key_keycodes", "settings_key_scancodes",
            "input_key_keycodes", "app_keys", "restore_key_services", "live_tv_package", "live_tv_action",
            "live_tv_input_id", "hidden_apps", "dock_apps", "locale"};

    final String id;
    final JSONObject config;

    Theme(String id, JSONObject config) {
        this.id = id;
        this.config = config;
    }

    String name(String language) {
        JSONObject names = config.optJSONObject("theme_name");
        return names == null ? id : names.optString(language, names.optString("en", id));
    }

    /** What to write to the TV: this theme, with the TV's own keys from the config already there (null: none). */
    static JSONObject forTv(JSONObject theme, JSONObject current, String id) throws JSONException {
        JSONObject out = new JSONObject(theme.toString());
        out.put("theme_id", id);
        if (current == null) return out;
        for (String key : KEPT) {
            if (current.has(key)) out.put(key, current.get(key));
            else out.remove(key);
        }
        return out;
    }

    /** The id of the theme in a config on the TV; one from before themes had ids is recognised by its colour. */
    static String idOf(JSONObject current, Iterable<Theme> themes) {
        if (current == null) return null;
        String id = current.optString("theme_id", "");
        if (!id.isEmpty()) return id;
        for (Theme t : themes) {
            if (current.optBoolean("material_you")
                    && t.config.optString("seed_color").equalsIgnoreCase(current.optString("seed_color"))) return t.id;
        }
        return null;
    }
}
