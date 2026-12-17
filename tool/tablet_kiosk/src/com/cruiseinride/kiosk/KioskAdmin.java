package com.cruiseinride.kiosk;

import android.app.admin.DeviceAdminReceiver;

/** Lets the app be the device owner (set once with `adb shell dpm set-device-owner`). */
public class KioskAdmin extends DeviceAdminReceiver {}
