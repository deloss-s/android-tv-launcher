package com.gathin.tvhome.manager;

import static org.junit.Assert.*;

import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;

import java.util.Collections;

public class ThemeTest {
    private JSONObject look;

    @Before public void theme() throws Exception {
        look = json("{'seed_color':'#6750A4','columns':5,'key_filter':false,'live_tv_package':'com.tcl.tv','theme_name':{'en':'Violet','ru':'Ф'}}");
    }

    private static JSONObject json(String s) throws Exception { return new JSONObject(s.replace('\'', '"')); }

    @Test public void aNewThemeKeepsWhatBelongsToTheTv() throws Exception {
        JSONObject out = Theme.forTv(look, json("{'seed_color':'#00FF00','columns':4,'key_filter':true,'stock_home_redirect':'x.y'}"), "violet");
        assertEquals("#6750A4", out.getString("seed_color"));
        assertEquals(5, out.getInt("columns"));
        assertTrue(out.getBoolean("key_filter"));
        assertEquals("x.y", out.getString("stock_home_redirect"));
        assertFalse(out.has("live_tv_package"));
        assertEquals("violet", out.getString("theme_id"));
    }

    @Test public void aFirstInstallTakesTheThemeAsItIs() throws Exception {
        JSONObject out = Theme.forTv(look, null, "violet");
        assertEquals("com.tcl.tv", out.getString("live_tv_package"));
    }

    @Test public void findsTheThemeOnTheTv() throws Exception {
        Iterable<Theme> themes = Collections.singletonList(new Theme("violet", look));
        assertNull(Theme.idOf(null, themes));
        assertEquals("blue", Theme.idOf(json("{'theme_id':'blue'}"), themes));
        assertEquals("violet", Theme.idOf(json("{'material_you':true,'seed_color':'#6750a4'}"), themes));
        assertNull(Theme.idOf(json("{'columns':4}"), themes));
    }

    @Test public void nameFollowsTheLanguage() throws Exception {
        assertEquals("Ф", new Theme("violet", look).name("ru"));
        assertEquals("Violet", new Theme("violet", look).name("de"));
    }
}
