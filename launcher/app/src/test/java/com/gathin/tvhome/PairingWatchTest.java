package com.gathin.tvhome;

import static org.junit.Assert.*;

import org.junit.Test;

import java.util.Arrays;

public class PairingWatchTest {
    @Test public void readsThePairingScreen() {
        assertArrayEquals(new String[]{"012345", "192.168.1.7", "37123"},
                PairingWatch.find(Arrays.asList("Pair with device", "Wi-Fi pairing code", "012345", "IP address & Port", "192.168.1.7:37123")));
    }

    @Test public void anyOtherScreenIsLeftAlone() {
        assertNull(PairingWatch.find(Arrays.asList("Wireless debugging", "192.168.1.7:37123")));
        assertNull(PairingWatch.find(Arrays.asList("123456")));
        assertFalse(PairingWatch.isSettings("com.bank.app"));
        assertTrue(PairingWatch.isSettings("com.android.tv.settings"));
    }
}
