#pragma once
#define POINTING_DEVICE_AUTO_MOUSE_ENABLE
#define AUTO_MOUSE_DEFAULT_LAYER 3 // _MOUSE
#define AUTO_MOUSE_TIME 650
// Right sensor sits 90 degrees round in its cup (Dec 4: rolling left moved the pointer down).
#define RIGHT_BALL_ANGLE 90.0f
// Up for the thumb lies 68 degrees clockwise of the sensor's up: 73 flicks on December 29, 2026.
#define LEFT_BALL_ANGLE -68.0f
// After the turn, up and down were reversed (Dec 4).
#define RIGHT_BALL_FLIP_Y

// The Mac sets key colors over raw HID; the USB half passes the other half's LEDs across the split link.
#define SPLIT_TRANSACTION_IDS_USER USER_SYNC_LEDS
