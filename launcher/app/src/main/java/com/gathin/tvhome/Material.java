package com.gathin.tvhome;

import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;

/**
 * Theme "material_you": a small Material 3 dark palette built from one seed colour, and the pieces the launcher
 * styles with it (top-bar pills, focus ring, dock band). Tones follow Material's names; they are HSL
 * approximations, close enough on a TV and without the colour-science library.
 */
final class Material {

    final int primary;              // tone 80: focus ring, focused pill
    final int onPrimary;            // tone 20: text on primary
    final int primaryContainer;     // tone 30: active (reorder) pill
    final int onPrimaryContainer;   // tone 90
    final int tertiary;             // hue +60, tone 80: the greeting
    final int surface;              // tone 6
    final int surfaceContainer;     // tone 12: dock band
    final int surfaceContainerHigh; // tone 20: resting pill
    final int onSurface;            // tone 90
    final int onSurfaceVariant;     // tone 75: date, secondary text

    Material(int seed) {
        float[] hsl = new float[3];
        rgbToHsl(seed, hsl);
        float h = hsl[0];
        primary = tone(h, 0.85f, 80);
        onPrimary = tone(h, 0.55f, 20);
        primaryContainer = tone(h, 0.45f, 30);
        onPrimaryContainer = tone(h, 0.9f, 90);
        tertiary = tone((h + 60f) % 360f, 0.7f, 80);
        surface = tone(h, 0.14f, 6);
        surfaceContainer = tone(h, 0.14f, 12);
        surfaceContainerHigh = tone(h, 0.14f, 20);
        onSurface = tone(h, 0.2f, 92);
        onSurfaceVariant = tone(h, 0.18f, 75);
    }

    /** The resting, focused and active looks of a top-bar pill (42dp tall, fully round). */
    Drawable pill(float density) {
        float r = 21f * density;
        StateListDrawable d = new StateListDrawable();
        d.addState(new int[]{android.R.attr.state_focused}, round(primary, r));
        d.addState(new int[]{android.R.attr.state_activated}, round(primaryContainer, r));
        d.addState(new int[0], round(0xD9000000 | (surfaceContainerHigh & 0xFFFFFF), r));
        return d;
    }

    ColorStateList pillText() {
        return new ColorStateList(new int[][]{{android.R.attr.state_focused}, {android.R.attr.state_activated}, {}},
                new int[]{onPrimary, onPrimaryContainer, onSurface});
    }

    /** The palette in use (MainActivity sets it), for views built outside MainActivity; null: classic look. */
    static Material current;

    /** A popup menu: the panel in a rounded surface container, each focusable row filled with primary on focus. */
    void stylePopup(android.view.View panel, float density) {
        stylePanel(panel, density);
        styleRows(panel, density);
    }

    /** A dialog or popup panel: a rounded, nearly opaque surface container. */
    void stylePanel(android.view.View panel, float density) {
        panel.setBackground(round(0xF2000000 | (surfaceContainer & 0xFFFFFF), 28f * density));
    }

    /** A secondary line on a row that turns primary when focused: readable on both. */
    ColorStateList dimText() {
        return new ColorStateList(new int[][]{{android.R.attr.state_focused}, {}},
                new int[]{onPrimary, onSurfaceVariant});
    }

    void styleRows(android.view.View v, float density) {
        if (v.isFocusable() && v instanceof android.view.ViewGroup || v.isFocusable() && v.getBackground() != null) {
            StateListDrawable d = new StateListDrawable();
            d.addState(new int[]{android.R.attr.state_focused}, round(primary, 16f * density));
            d.addState(new int[0], round(0, 16f * density));
            v.setBackground(d);
        }
        if (v instanceof android.widget.TextView && v.isDuplicateParentStateEnabled()) {
            android.widget.TextView t = (android.widget.TextView) v;
            t.setTextColor(v.getId() == R.id.status ? dimText() : pillText());
            // Medium for the small status line, so it reads on the primary fill. Rows are styled as they are
            // made (MainActivity.inputRow), before the menu measures its widest row.
            if (v.getId() == R.id.status && android.os.Build.VERSION.SDK_INT >= 28) {
                t.setTypeface(android.graphics.Typeface.create(t.getTypeface(), 500, false));
            }
        } else if (v instanceof android.widget.ImageView && v.isDuplicateParentStateEnabled()
                && ((android.widget.ImageView) v).getImageTintList() != null) {
            ((android.widget.ImageView) v).setImageTintList(pillText());
        }
        if (v instanceof android.view.ViewGroup) {
            android.view.ViewGroup g = (android.view.ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) styleRows(g.getChildAt(i), density);
        }
    }

    /** The dock band: a translucent surface container, no edge line. */
    int dockBand() {
        return 0xCC000000 | (surfaceContainer & 0xFFFFFF);
    }

    private static GradientDrawable round(int color, float radius) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(radius);
        return g;
    }

    /** A colour of this hue and HSL saturation at a Material-like tone (0 black .. 100 white). */
    static int tone(float hue, float saturation, float tone) {
        return hslToRgb(hue, saturation, tone / 100f);
    }

    static void rgbToHsl(int c, float[] out) {
        float r = Color.red(c) / 255f, g = Color.green(c) / 255f, b = Color.blue(c) / 255f;
        float max = Math.max(r, Math.max(g, b)), min = Math.min(r, Math.min(g, b));
        float l = (max + min) / 2f, h = 0f, s = 0f;
        if (max != min) {
            float d = max - min;
            s = l > 0.5f ? d / (2f - max - min) : d / (max + min);
            if (max == r) h = (g - b) / d + (g < b ? 6f : 0f);
            else if (max == g) h = (b - r) / d + 2f;
            else h = (r - g) / d + 4f;
            h *= 60f;
        }
        out[0] = h;
        out[1] = s;
        out[2] = l;
    }

    static int hslToRgb(float h, float s, float l) {
        float c = (1f - Math.abs(2f * l - 1f)) * s;
        float hp = (h % 360f) / 60f;
        float x = c * (1f - Math.abs(hp % 2f - 1f));
        float r = 0, g = 0, b = 0;
        if (hp < 1) { r = c; g = x; }
        else if (hp < 2) { r = x; g = c; }
        else if (hp < 3) { g = c; b = x; }
        else if (hp < 4) { g = x; b = c; }
        else if (hp < 5) { r = x; b = c; }
        else { r = c; b = x; }
        float m = l - c / 2f;
        return Color.rgb(Math.round((r + m) * 255f), Math.round((g + m) * 255f), Math.round((b + m) * 255f));
    }
}
