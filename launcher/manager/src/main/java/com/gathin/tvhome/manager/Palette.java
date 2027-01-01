package com.gathin.tvhome.manager;

import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;

/** The launcher's Material palette (its Material.java), from the same seed colour. */
final class Palette {
    final int primary, onPrimary, tertiary, surface, container, containerHigh, onSurface, onSurfaceVariant;

    Palette(int seed) {
        float[] hsv = new float[3];
        Color.colorToHSV(seed, hsv);
        float h = hsv[0];   // the same hue in HSV and HSL
        primary = tone(h, 0.85f, 80);
        onPrimary = tone(h, 0.55f, 20);
        tertiary = tone((h + 60f) % 360f, 0.7f, 80);
        surface = tone(h, 0.14f, 6);
        container = tone(h, 0.14f, 12);
        containerHigh = tone(h, 0.14f, 20);
        onSurface = tone(h, 0.2f, 92);
        onSurfaceVariant = tone(h, 0.18f, 75);
    }

    private static int tone(float h, float s, float tone) {
        float l = tone / 100f, v = l + s * Math.min(l, 1f - l);   // HSL to HSV
        return Color.HSVToColor(new float[]{h, v == 0f ? 0f : 2f * (1f - l / v), v});
    }

    static GradientDrawable round(int color, float radius) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(radius);
        return d;
    }

    static int alpha(int color, int alpha) {
        return alpha << 24 | color & 0xFFFFFF;
    }
}
