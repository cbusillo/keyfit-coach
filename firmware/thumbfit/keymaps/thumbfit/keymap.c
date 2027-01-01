// Thumb Fit v1 test keymap. Keys follow the printed caps; thumb keys are placeholders until the thumb test
// picks the best spots. See the matrix note above the keymaps.
#include QMK_KEYBOARD_H
#include "print.h"
#include "transactions.h"
#include "raw_hid.h"
#include "split_util.h"
#include "synchronization_util.h"
#include <math.h>
#include <stdlib.h>

enum layers { _BASE, _NAV, _SYM, _MOUSE };
// VIA numbers custom keycodes from QK_KB_0, in this order (firmware/via.json names them).
enum custom_keycodes { DRAG_SCROLL = QK_KB_0, SNIPE, SPD_DN, SPD_UP };

#define ____ KC_TRNS
#define XXXX KC_NO

// Raw matrix [row][col], 14 x 7, measured Dec 4 2026 (firmware/tools/gen_keymap.py writes this block).
const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {
  [_BASE] = { // outer columns: Shift bottom, Enter right home, Cmd Tab Esc left; 10 deg thumbs: Space (hold Nav), Backspace (hold Sym)
    {XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , LT(_NAV, KC_SPC)},
    {XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    },
    {KC_LSFT , KC_Z    , KC_X    , KC_C    , KC_V    , KC_B    , XXXX    },
    {KC_LGUI , KC_A    , KC_S    , KC_D    , KC_F    , KC_G    , XXXX    },
    {KC_TAB  , KC_Q    , KC_W    , KC_E    , KC_R    , KC_T    , XXXX    },
    {KC_ESC  , KC_1    , KC_2    , KC_3    , KC_4    , KC_5    , XXXX    },
    {KC_ESC  , KC_LGUI , MO(_NAV), KC_LSFT , XXXX    , KC_TAB  , XXXX    },
    {XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    },
    {XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    },
    {XXXX    , KC_N    , KC_M    , KC_COMM , KC_DOT  , KC_SLSH , KC_RSFT },
    {XXXX    , KC_H    , KC_J    , KC_K    , KC_L    , KC_SCLN , KC_ENT  },
    {XXXX    , KC_Y    , KC_U    , KC_I    , KC_O    , KC_P    , KC_QUOT },
    {XXXX    , KC_6    , KC_7    , KC_8    , KC_9    , KC_0    , KC_MINS },
    {LT(_SYM, KC_BSPC), KC_ENT  , KC_LCTL , MO(_SYM), KC_RALT , KC_DEL  , XXXX    }
  },
  [_NAV] = { // hold left thumb 210 deg or Space: arrows on HJKL, page keys on YUIO; B = flashing mode (left)
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , QK_BOOT , ____    },
    {____    , KC_LCTL , KC_LALT , KC_LGUI , KC_LSFT , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , KC_LEFT , KC_DOWN , KC_UP   , KC_RGHT , ____    , ____    },
    {____    , KC_HOME , KC_PGDN , KC_PGUP , KC_END  , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    }
  },
  [_SYM] = { // hold right thumb 210 deg or Backspace: symbols left, ` on the left outer number key, F-keys; - = flashing mode (right)
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , KC_PERC , KC_CIRC , KC_LBRC , KC_RBRC , KC_PIPE , ____    },
    {____    , KC_HASH , KC_DLR  , KC_LPRN , KC_RPRN , KC_EQL  , ____    },
    {____    , KC_EXLM , KC_AT   , KC_LCBR , KC_RCBR , KC_PLUS , ____    },
    {KC_GRV  , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , KC_AMPR , KC_ASTR , KC_UNDS , KC_BSLS , KC_F12  , ____    },
    {____    , KC_F6   , KC_F7   , KC_F8   , KC_F9   , KC_F10  , QK_BOOT },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    }
  },
  [_MOUSE] = { // on by itself while the ball moves: J K L click, ; scrolls, H precision, U slower, I faster; thumb keys as below
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , SNIPE   , MS_BTN1 , MS_BTN2 , MS_BTN3 , DRAG_SCROLL, ____    },
    {____    , ____    , SPD_DN  , SPD_UP  , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    },
    {____    , ____    , ____    , ____    , ____    , ____    , ____    }
  },
};

// --- trackballs ---------------------------------------------------------------------------------------------
// Each sensor sits at an angle in its cup; rotate its motion so rolling the ball away from you moves the pointer
// up. Angles are set by the calibration step (degrees, counterclockwise).
#ifndef RIGHT_BALL_ANGLE
#    define RIGHT_BALL_ANGLE 0.0f
#endif
#ifndef LEFT_BALL_ANGLE
#    define LEFT_BALL_ANGLE 0.0f
#endif
#define SCROLL_DIVISOR 24.0f // ball counts per scroll step
#define SNIPE_DIVISOR 3.0f   // precision mode slows the pointer this much

static bool  drag_scroll = false, sniping = false;
// Pointer speed multiplier for the right ball in percent, tuned with U/I on the mouse layer and kept in EEPROM.
#define POINTER_SPEED_MIN 25
#define POINTER_SPEED_MAX 800
static uint16_t speed_pct = 100;
// Scroll speed in percent, tuned with the same two keys while ; is held.
#define SCROLL_SPEED_MIN 10
#define SCROLL_SPEED_MAX 400
static uint16_t scroll_pct = 40;
// A trial: the left ball scrolls, up and down only. Off until the Mac turns it on.
static bool left_scrolls = false;
// A thumb coming off a key can brush the ball, so it is not listened to for this long after one.
#define LEFT_QUIET_AFTER_KEY_MS 300
static uint32_t last_key = 0;
// A roll scrolls once it has gone this far without a pause, about 3 mm, and then from its beginning. In 12 lessons
// a resting thumb left the ball 142 counts away at most, and one of 49 touches went past this on its way; flicks went 281 and more.
#define LEFT_START_COUNTS 180.0f
#define LEFT_PAUSE_MS 150
static float    move_x = 0, move_y = 0;
static float scroll_h = 0, scroll_v = 0, left_v = 0, snipe_x = 0, snipe_y = 0;
// Ball motion and wheel steps since the last console line, for the coach (see "console lines" below).
static float   left_moved_x = 0, left_moved_y = 0, right_moved_x = 0, right_moved_y = 0;
static int32_t wheel_v = 0, wheel_h = 0;

static void rotate(float angle_deg, int16_t x, int16_t y, float *ox, float *oy) {
    float a = angle_deg * (float)M_PI / 180.0f, c = cosf(a), s = sinf(a);
    *ox = x * c - y * s;
    *oy = x * s + y * c;
}

// Scrolling locks to one axis: a roll counts as sideways only when it is clearly sideways (twice the vertical),
// so a slightly crooked vertical roll never scrolls sideways.
static void to_scroll(report_mouse_t *r, float x, float y) {
    if (fabsf(x) > 2.0f * fabsf(y)) {
        scroll_h += x * scroll_pct / 100.0f / SCROLL_DIVISOR;
        scroll_v = 0;
    } else {
        scroll_v += -y * scroll_pct / 100.0f / SCROLL_DIVISOR;
        scroll_h = 0;
    }
    r->h = (int8_t)scroll_h; r->v = (int8_t)scroll_v;
    scroll_h -= r->h; scroll_v -= r->v;
    r->x = 0; r->y = 0;
}

// While a mouse button is down the pointer stays put until the ball has clearly moved, so a click is not taken for a
// drag: a click moves the ball by a few counts, and 60 is about 1 mm of roll.
#define DRAG_START_COUNTS 60.0f

static bool holds_still(float x, float y) {
    static float moved_x = 0, moved_y = 0;
    static bool  dragging = false;
    if (!mousekey_get_report().buttons) {
        moved_x = moved_y = 0;
        dragging = false;
        return false;
    }
    moved_x += x; moved_y += y;
    if (hypotf(moved_x, moved_y) >= DRAG_START_COUNTS) dragging = true;
    return !dragging;
}

static float    left_roll_x = 0, left_roll_y = 0;
static bool     left_rolling = false;
static uint32_t left_last_moved = 0;

// Whether the left ball's movement is a roll by now. The report that makes it one stands for all of it so far.
static bool left_roll_starts(float *x, float *y) {
    if (*x == 0 && *y == 0) return left_rolling;
    if (timer_elapsed32(left_last_moved) > LEFT_PAUSE_MS) {
        left_roll_x = left_roll_y = 0;
        left_rolling = false;
    }
    left_last_moved = timer_read32();
    if (left_rolling) return true;
    left_roll_x += *x;
    left_roll_y += *y;
    if (hypotf(left_roll_x, left_roll_y) < LEFT_START_COUNTS) return false;
    left_rolling = true;
    *x = left_roll_x;
    *y = left_roll_y;
    return true;
}

report_mouse_t pointing_device_task_combined_user(report_mouse_t left, report_mouse_t right) {
    float lx, ly, rx, ry;
    rotate(LEFT_BALL_ANGLE, left.x, left.y, &lx, &ly);
    rotate(RIGHT_BALL_ANGLE, right.x, right.y, &rx, &ry);
#ifdef RIGHT_BALL_FLIP_Y
    ry = -ry;
#endif
    left_moved_x += lx; left_moved_y += ly; right_moved_x += rx; right_moved_y += ry;
    // The left ball never moves the pointer or scrolls sideways: thumbs on the left keys kept rolling it and switching
    // tabs. Its motion reaches the console either way, so the coach can see the thumb rest on it.
    left = (report_mouse_t){0};
    if (left_scrolls && timer_elapsed32(last_key) >= LEFT_QUIET_AFTER_KEY_MS) {
        if (left_roll_starts(&lx, &ly) && fabsf(lx) <= 2.0f * fabsf(ly)) left_v += -ly * scroll_pct / 100.0f / SCROLL_DIVISOR;
        left.v = (int8_t)left_v;
        left_v -= left.v;
    } else {
        left_v = left_roll_x = left_roll_y = 0;
        left_rolling = false;
    }
    bool still = holds_still(rx, ry);
    if (drag_scroll) {
        to_scroll(&right, rx, ry);
    } else if (still) {
        right.x = right.y = 0;
    } else if (sniping) {
        snipe_x += rx / SNIPE_DIVISOR; snipe_y += ry / SNIPE_DIVISOR;
        right.x = (int8_t)snipe_x; right.y = (int8_t)snipe_y;
        snipe_x -= right.x; snipe_y -= right.y;
    } else {
        move_x += rx * speed_pct / 100.0f; move_y += ry * speed_pct / 100.0f;
        int16_t ox = (int16_t)move_x, oy = (int16_t)move_y;
        ox = ox > 127 ? 127 : ox < -127 ? -127 : ox;
        oy = oy > 127 ? 127 : oy < -127 ? -127 : oy;
        right.x = ox; right.y = oy;
        move_x -= ox; move_y -= oy;
    }
    report_mouse_t combined = pointing_device_combine_reports(left, right);
    wheel_v += combined.v; wheel_h += combined.h;
    return combined;
}

// --- console lines for the coach --------------------------------------------------------------------------
// Every line ends with the board's clock in ms, so the coach can time events on the board's own clock.
//   KEY <row> <col> <pressed> <ms>      every key press and release, whatever the key does
//   LAYER <highest> <mask> <ms>         every layer change, including the mouse layer turning itself on and off
//   MOVE <L|R> <x> <y> <ms>             ball motion (after rotation) summed over the last 50 ms
//   SCROLL <v> <h> <ms>                 wheel steps sent to the computer over the last 50 ms (right-ball drag scroll)
//   SPEED <n>%                          pointer speed after U/I on the mouse layer
//   SCROLLSPEED <n>%                    scroll speed after U/I while ; scrolls
//   TICK <ms>                           once a second, so the coach knows the board is there and can sync clocks
//   PRACTICE <0|1> <ms>                 practice mode turning off or on (see KEYFIT_PRACTICE)
#define MOTION_LINE_MS 50
#define TICK_LINE_MS 1000

static void print_ball_motion(char side, float *x, float *y) {
    long ix = (long)*x, iy = (long)*y;
    if (!ix && !iy) return;
    uprintf("MOVE %c %ld %ld %lu\n", side, ix, iy, timer_read32());
    *x -= ix; *y -= iy;
}

// --- key LEDs ------------------------------------------------------------------------------------------------
// The Mac decides every color and sends it over raw HID (VIA's interface): 0x60 sets up to 7 LEDs as
// [0x60, count, (index, r, g, b) x count], 0x61 turns all off. Nothing is stored. The Lemon powers the LEDs only
// while GPIO11 is on (Cosmos's generated keymap did this; without it the LEDs stay dark).
#define LED_POWER_PIN GP11
#define LED_POWER_ON 1
#define KEYFIT_LEDS_SET 0x60
#define KEYFIT_LEDS_OFF 0x61
// 0x62 reports [0x62, power pin level, lighting enabled, lit LEDs]; 0x63 [0x63, level] drives the power pin to that
// level from now on (until restart), so the Mac can find the working level without another flash. Cosmos's code
// says 1 for these Lemons and 0 for Lemon Wired v0.4.
#define KEYFIT_LEDS_STATUS 0x62
#define KEYFIT_LEDS_POWER_LEVEL 0x63
#define LEDS_PER_BATCH 7
// Practice mode: [0x64, 1] turns it on and must be repeated at least every PRACTICE_TIMEOUT_MS; [0x64, 0] turns it
// off. While it is on, the keyboard sends the computer no key or pointer reports, so drills can use real chords
// (Cmd+Tab, Cmd+Q) without them reaching macOS, while every console line (KEY, LAYER, MOVE, ...) still goes out as
// usual. With no word from the Mac for PRACTICE_TIMEOUT_MS (KeyFit hung or quit, cable out), and at power-up, it is
// off: the default is always normal typing. Only the USB half talks to the computer, so the other half needs no
// copy of the mode. The reply is [0x64, mode now].
#define KEYFIT_PRACTICE 0x64
// 0x65 reports on both halves; 0x66 sets the speeds and the left ball's trial, on both halves; 0x67 copies this half's keymap
// and speeds to the other one, and never by itself: only the Mac knows which half is right; 0x68 followed by "UP" goes into flashing mode, for the coach's Update button. The replies are below.
#define KEYFIT_STATUS 0x65
#define KEYFIT_SPEEDS 0x66
#define KEYFIT_COPY_KEYMAP 0x67
#define KEYFIT_UPDATE 0x68
#define PRACTICE_TIMEOUT_MS 2000

typedef struct {
    uint8_t count;
    uint8_t leds[LEDS_PER_BATCH][4];
} led_batch_t;

static uint8_t led_colors[RGB_MATRIX_LED_COUNT][3];
static bool    led_changed[RGB_MATRIX_LED_COUNT];
static bool    led_power;
static uint8_t power_on_level = LED_POWER_ON;

static void set_led(uint8_t index, uint8_t red, uint8_t green, uint8_t blue, bool share) {
    if (index >= RGB_MATRIX_LED_COUNT) return;
    led_colors[index][0] = red;
    led_colors[index][1] = green;
    led_colors[index][2] = blue;
    led_changed[index] = share;
}

// --- the other half --------------------------------------------------------------------------------------------
// Each half has its own firmware, keymap and speeds, and uses them only while the cable is in it. What the Mac changes on
// one is passed to the other over the split link, so moving the cable changes nothing.
//
// Everything goes through the one message the halves already have. A new one would change how they greet each other, and a
// half with older firmware would fall silent until it was flashed too. LED batches start with a count of at most 7; the
// first byte of these is higher. Older firmware takes such a message for LEDs that do not exist, and answers nothing.
//
// The serial link does not check what it carries, so these messages end in a checksum of their own. A keymap is gathered
// whole, checked against its sum and only then stored: a garbled or broken-off copy changes nothing.
#define OTHER_ASK 0xF0
#define OTHER_KEYS 0xF1   // offset high, offset low, then OTHER_PART bytes of the keymap as stored
#define OTHER_STORE 0xF2  // the keymap's sum: everything has been sent
#define OTHER_SPEEDS 0xF3 // the 4 stored bytes
#define OTHER_ANSWER 0x4B
#define OTHER_SIZE 32
#define OTHER_PART 26
#define OTHER_EVERY_MS 5  // between messages of a copy, so typing is never held up
#define OTHER_TRIES 50    // in a row, then the copy is given up; the Mac sees that the halves still differ
#define KEYMAP_BYTES (DYNAMIC_KEYMAP_LAYER_COUNT * MATRIX_ROWS * MATRIX_COLS * 2)

// Which firmware this is: flash.sh sums its source, and the coach sums the same files to know whether a half is behind.
#ifndef KEYFIT_BUILD
#    define KEYFIT_BUILD 0
#endif

typedef struct __attribute__((packed)) {
    uint8_t  answer; // OTHER_ANSWER from firmware that knows these messages
    uint8_t  taken;  // the message just sent arrived whole and was accepted
    uint32_t build;
    uint32_t keymap;
    uint32_t speeds;
    uint16_t check;
} half_t;

// What this half says of itself. The link's own thread reads it, so it is written under the link's lock.
static half_t this_half = {.answer = OTHER_ANSWER, .build = KEYFIT_BUILD};
static half_t other_half; // answer is 0 until the other half has said anything

// What came from the other half. The link's thread fills these under the lock; once `to_store` is set they are housekeeping's
// alone until it is cleared.
static uint8_t  gathered[KEYMAP_BYTES];
static uint32_t gathered_sum, gathered_speeds;
static uint8_t  to_store; // OTHER_STORE or OTHER_SPEEDS, or 0

// What this half is telling the other.
static uint16_t copy_from = KEYMAP_BYTES + 1; // the next byte to send; KEYMAP_BYTES when only OTHER_STORE is left
static bool     share_speeds;

static uint16_t check_of(const uint8_t *data, uint8_t size) { // Fletcher-16
    uint16_t a = 1, b = 0;
    for (uint8_t i = 0; i < size; i++) {
        a = (a + data[i]) % 255;
        b = (b + a) % 255;
    }
    return b << 8 | a;
}

static uint32_t sum_of(uint32_t sum, const uint8_t *data, uint16_t size) { // FNV-1a
    for (uint16_t i = 0; i < size; i++) sum = (sum ^ data[i]) * 16777619u;
    return sum;
}

static uint32_t keymap_sum(void) {
    uint32_t sum = 2166136261u;
    uint8_t  part[28];
    for (uint16_t at = 0; at < KEYMAP_BYTES; at += sizeof(part)) {
        uint8_t size = MIN(sizeof(part), KEYMAP_BYTES - at);
        dynamic_keymap_get_buffer(at, size, part);
        sum = sum_of(sum, part, size);
    }
    return sum;
}

static void use_speeds(uint32_t saved) {
    // The pointer's speed in the low half, scrolling's above it, and the left ball's trial in the top bit.
    uint16_t pointer = saved & 0xFFFF, scroll = saved >> 16 & 0x7FFF;
    bool     known = pointer >= POINTER_SPEED_MIN && pointer <= POINTER_SPEED_MAX;
    if (known) speed_pct = pointer;
    if (scroll >= SCROLL_SPEED_MIN && scroll <= SCROLL_SPEED_MAX) scroll_pct = scroll;
    if (known) left_scrolls = saved >> 31;
}

static uint32_t stored_speeds(void) {
    return (uint32_t)left_scrolls << 31 | (uint32_t)scroll_pct << 16 | speed_pct;
}

// After anything stored here has changed.
static void describe_this_half(void) {
    uint32_t keymap = keymap_sum(), speeds = stored_speeds();
    split_shared_memory_lock();
    this_half.keymap = keymap;
    this_half.speeds = speeds;
    split_shared_memory_unlock();
}

static void save_speeds(void) {
    eeconfig_update_user(stored_speeds());
    describe_this_half();
}

// Runs in the link's thread, under its lock, while the other half waits: it only copies memory. Storing is housekeeping's.
static void receive_from_other(uint8_t in_length, const void *in_data, uint8_t out_length, void *out_data) {
    const uint8_t *data = in_data;
    if (data[0] < OTHER_ASK) {
        const led_batch_t *batch = in_data;
        for (uint8_t i = 0; i < batch->count && i < LEDS_PER_BATCH; i++) {
            set_led(batch->leds[i][0], batch->leds[i][1], batch->leds[i][2], batch->leds[i][3], false);
        }
        return;
    }
    if (out_length != sizeof(half_t)) return;
    bool whole = in_length == OTHER_SIZE && check_of(data, OTHER_SIZE - 2) == (data[OTHER_SIZE - 2] << 8 | data[OTHER_SIZE - 1]);
    bool taken = false;
    if (whole && !to_store) {
        if (data[0] == OTHER_KEYS) {
            uint16_t at = data[1] << 8 | data[2];
            if (at < KEYMAP_BYTES) {
                memcpy(&gathered[at], &data[3], MIN(OTHER_PART, KEYMAP_BYTES - at));
                taken = true;
            }
        } else if (data[0] == OTHER_STORE || data[0] == OTHER_SPEEDS) {
            memcpy(data[0] == OTHER_STORE ? &gathered_sum : &gathered_speeds, &data[1], 4);
            to_store = data[0];
            taken = true;
        }
    }
    half_t answer = this_half;
    answer.taken = taken;
    answer.check = check_of((const uint8_t *)&answer, sizeof(answer) - 2);
    memcpy(out_data, &answer, sizeof(answer));
}

static void store_what_came(void) {
    split_shared_memory_lock();
    uint8_t what = to_store;
    split_shared_memory_unlock();
    if (!what) return;
    if (what == OTHER_STORE) {
        if (sum_of(2166136261u, gathered, KEYMAP_BYTES) == gathered_sum) dynamic_keymap_set_buffer(0, KEYMAP_BYTES, gathered);
        describe_this_half();
    } else {
        use_speeds(gathered_speeds);
        save_speeds();
    }
    split_shared_memory_lock();
    to_store = 0;
    split_shared_memory_unlock();
}

// Sends one message and keeps what the other half says of itself. True when it took the message.
static bool tell_other(uint8_t *message) {
    uint16_t check = check_of(message, OTHER_SIZE - 2);
    message[OTHER_SIZE - 2] = check >> 8;
    message[OTHER_SIZE - 1] = check & 0xFF;
    half_t answer = {0};
    if (!transaction_rpc_exec(USER_SYNC_LEDS, OTHER_SIZE, message, sizeof(answer), &answer)) return false;
    if (answer.answer != OTHER_ANSWER || answer.check != check_of((const uint8_t *)&answer, sizeof(answer) - 2)) return false;
    other_half = answer;
    return answer.taken;
}

// On the USB half.
static void talk_to_other(void) {
    static uint32_t asked = 0, told = 0;
    static uint8_t  refused = 0;
    if (!is_keyboard_master()) return;
    bool telling = other_half.answer == OTHER_ANSWER && (share_speeds || copy_from <= KEYMAP_BYTES);
    if (telling && timer_elapsed32(told) >= OTHER_EVERY_MS) {
        uint8_t message[OTHER_SIZE] = {0};
        bool    speeds = share_speeds;
        if (speeds) {
            uint32_t now = stored_speeds();
            message[0] = OTHER_SPEEDS;
            memcpy(&message[1], &now, 4);
        } else if (copy_from < KEYMAP_BYTES) {
            message[0] = OTHER_KEYS;
            message[1] = copy_from >> 8;
            message[2] = copy_from & 0xFF;
            dynamic_keymap_get_buffer(copy_from, MIN(OTHER_PART, KEYMAP_BYTES - copy_from), &message[3]);
        } else {
            uint32_t sum = keymap_sum();
            message[0] = OTHER_STORE;
            memcpy(&message[1], &sum, 4);
        }
        if (tell_other(message)) {
            refused = 0;
            if (speeds) share_speeds = false;
            else copy_from = copy_from < KEYMAP_BYTES ? MIN(copy_from + OTHER_PART, KEYMAP_BYTES) : KEYMAP_BYTES + 1;
        } else if (++refused >= OTHER_TRIES) {
            refused = 0;
            share_speeds = false;
            copy_from = KEYMAP_BYTES + 1;
        }
        told = timer_read32();
    }
    if (timer_elapsed32(asked) < 1000) return;
    asked = timer_read32();
    // All ones after the first byte: LED numbers older firmware does not have.
    uint8_t ask[OTHER_SIZE];
    memset(ask, 0xFF, sizeof(ask));
    ask[0] = OTHER_ASK;
    other_half.answer = 0;
    tell_other(ask);
}

static void put32(uint8_t *to, uint32_t value) {
    for (uint8_t i = 0; i < 4; i++) to[i] = value >> (24 - 8 * i);
}

// [.., side (1 left), answers (1 when the other half does), builds here and there, keymap sums here and there, pointer %,
// scroll %, left ball scrolls, what is still to be copied (0 when done or given up), speeds are the same on both], numbers high byte first.
static void report_halves(uint8_t *data) {
    data[1] = is_keyboard_left();
    data[2] = other_half.answer == OTHER_ANSWER;
    put32(&data[3], this_half.build);
    put32(&data[7], other_half.build);
    put32(&data[11], this_half.keymap);
    put32(&data[15], other_half.keymap);
    data[19] = speed_pct >> 8; data[20] = speed_pct & 0xFF;
    data[21] = scroll_pct >> 8; data[22] = scroll_pct & 0xFF;
    data[23] = left_scrolls;
    uint16_t left = KEYMAP_BYTES + 1 - copy_from;
    data[24] = left >> 8; data[25] = left & 0xFF;
    data[26] = other_half.speeds == this_half.speeds;
}

// On the USB half: send LEDs changed since the last pass to the other half, a batch at a time.
static void share_leds(void) {
    if (!is_keyboard_master()) return;
    led_batch_t batch = {0};
    for (uint8_t index = 0; index < RGB_MATRIX_LED_COUNT && batch.count < LEDS_PER_BATCH; index++) {
        if (!led_changed[index]) continue;
        led_changed[index] = false;
        batch.leds[batch.count][0] = index;
        memcpy(&batch.leds[batch.count][1], led_colors[index], 3);
        batch.count++;
    }
    if (batch.count) transaction_rpc_send(USER_SYNC_LEDS, sizeof(batch), &batch);
}

static bool           practice;
static uint32_t       practice_heard;
static host_driver_t *usb_driver;
static host_driver_t  quiet_driver;

static void quiet_keyboard(report_keyboard_t *report) { if (!practice) usb_driver->send_keyboard(report); }
static void quiet_nkro(report_nkro_t *report) { if (!practice) usb_driver->send_nkro(report); }
static void quiet_mouse(report_mouse_t *report) { if (!practice) usb_driver->send_mouse(report); }
static void quiet_extra(report_extra_t *report) { if (!practice) usb_driver->send_extra(report); }

// The USB driver is installed after keyboard_post_init_user, so it is wrapped on the first housekeeping pass.
static void wrap_usb_driver(void) {
    host_driver_t *driver = host_get_driver();
    if (!driver || driver == &quiet_driver) return;
    usb_driver = driver;
    quiet_driver = *driver;
    quiet_driver.send_keyboard = quiet_keyboard;
    quiet_driver.send_nkro = quiet_nkro;
    quiet_driver.send_mouse = quiet_mouse;
    quiet_driver.send_extra = quiet_extra;
    host_set_driver(&quiet_driver);
}

// Space or Backspace pressed with Command, Control or Option down, not decided yet (pre_process_record_user).
static uint16_t held = KC_NO;
static keypos_t held_at;
static uint8_t  held_mods;
static bool     held_used;

static void set_practice(bool on) {
    if (on) practice_heard = timer_read32();
    if (on == practice) return;
    // Going quiet: the computer first sees every key up. Back to typing: whatever was held during practice is
    // dropped from the reports, so a key or button still down never reaches the computer as a press, and its
    // release changes nothing.
    // An undecided Space or Backspace is dropped too: its shortcut would otherwise go out on the other side of the change.
    if (!on) practice = false;
    if (held != KC_NO) layer_off(QK_LAYER_TAP_GET_LAYER(held));
    held = KC_NO;
    clear_keyboard();
    report_mouse_t mouse = pointing_device_get_report();
    mouse.buttons = 0;
    pointing_device_set_report(mouse);
    practice = on;
    uprintf("PRACTICE %u %lu\n", on, timer_read32());
}

static bool update_asked;

bool via_command_kb(uint8_t *data, uint8_t length) {
    switch (data[0]) {
        case KEYFIT_COPY_KEYMAP:
            describe_this_half();
            copy_from = 0;
            share_speeds = true;
            report_halves(data);
            break;
        case KEYFIT_SPEEDS: {
            // [.., pointer % high, low, scroll % high, low, left ball scrolls]; a speed out of range is left as it is.
            uint32_t wanted = (uint32_t)(data[5] == 1) << 31 | (uint32_t)(data[3] & 0x7F) << 24 | (uint32_t)data[4] << 16 | data[1] << 8 | data[2];
            use_speeds(wanted);
            save_speeds();
            share_speeds = true;
            report_halves(data);
            break;
        }
        case KEYFIT_STATUS:
            describe_this_half();
            report_halves(data);
            break;
        case KEYFIT_UPDATE:
            // The answer goes out first; housekeeping does the rest.
            update_asked = !practice && data[1] == 'U' && data[2] == 'P';
            data[1] = update_asked;
            break;
        case KEYFIT_PRACTICE:
            set_practice(data[1] == 1);
            data[1] = practice;
            break;
        case KEYFIT_LEDS_SET:
            for (uint8_t i = 0; i < data[1] && i < LEDS_PER_BATCH && 2 + i * 4 + 3 < length; i++) {
                const uint8_t *led = &data[2 + i * 4];
                set_led(led[0], led[1], led[2], led[3], true);
            }
            break;
        case KEYFIT_LEDS_OFF:
            for (uint8_t index = 0; index < RGB_MATRIX_LED_COUNT; index++) set_led(index, 0, 0, 0, true);
            break;
        case KEYFIT_LEDS_STATUS: {
            uint8_t lit = 0;
            for (uint8_t index = 0; index < RGB_MATRIX_LED_COUNT; index++) {
                if (led_colors[index][0] || led_colors[index][1] || led_colors[index][2]) lit++;
            }
            data[1] = gpio_read_pin(LED_POWER_PIN);
            data[2] = rgb_matrix_is_enabled();
            data[3] = lit;
            break;
        }
        case KEYFIT_LEDS_POWER_LEVEL:
            power_on_level = data[1] ? 1 : 0;
            led_power = !led_power; // force the next pass to write the pin
            break;
        default:
            return false;
    }
    raw_hid_send(data, length);
    return true;
}

bool rgb_matrix_indicators_advanced_user(uint8_t led_min, uint8_t led_max) {
    for (uint8_t index = led_min; index < led_max; index++) {
        rgb_matrix_set_color(index, led_colors[index][0], led_colors[index][1], led_colors[index][2]);
    }
    return false;
}

static void keep_led_power(void) {
    bool on = rgb_matrix_is_enabled();
    if (on == led_power && gpio_read_pin(LED_POWER_PIN) == (on ? power_on_level : !power_on_level)) return;
    led_power = on;
    gpio_write_pin(LED_POWER_PIN, on ? power_on_level : !power_on_level);
}

void housekeeping_task_user(void) {
    wrap_usb_driver();
    if (practice && timer_elapsed32(practice_heard) >= PRACTICE_TIMEOUT_MS) set_practice(false);
    keep_led_power();
    share_leds();
    store_what_came();
    talk_to_other();
    if (update_asked) {
        wait_ms(50);
        reset_keyboard();
    }
    static uint32_t last_motion = 0, last_tick = 0;
    if (timer_elapsed32(last_motion) >= MOTION_LINE_MS) {
        last_motion = timer_read32();
        print_ball_motion('L', &left_moved_x, &left_moved_y);
        print_ball_motion('R', &right_moved_x, &right_moved_y);
        if (wheel_v || wheel_h) {
            uprintf("SCROLL %ld %ld %lu\n", (long)wheel_v, (long)wheel_h, timer_read32());
            wheel_v = 0; wheel_h = 0;
        }
    }
    if (timer_elapsed32(last_tick) >= TICK_LINE_MS) {
        last_tick = timer_read32();
        uprintf("TICK %lu\n", last_tick);
    }
}

// A layer key held means its layer, even just after the ball moved: the mouse layer lies on top, and for 650 ms Space and
// then J clicked instead of moving. It stays off until the layer key is up.
layer_state_t layer_state_set_user(layer_state_t state) {
    layer_state_t held = state & ((layer_state_t)1 << _NAV | (layer_state_t)1 << _SYM);
    if (held) state = remove_auto_mouse_layer(state, true);
    set_auto_mouse_enable(!held);
    uprintf("LAYER %u %lu %lu\n", get_highest_layer(state), (uint32_t)state, timer_read32());
    return state;
}

// Only the right ball's pointer motion and clicks turn on the mouse layer. QMK's default also counts scrolling,
// so scrolling would turn J/K/L and the keys around them into mouse keys.
bool auto_mouse_activation(report_mouse_t report) {
    static int16_t travel_x = 0, travel_y = 0;
    travel_x += report.x; travel_y += report.y;
    bool active = abs(travel_x) > AUTO_MOUSE_THRESHOLD || abs(travel_y) > AUTO_MOUSE_THRESHOLD || report.buttons;
    if (active) travel_x = travel_y = 0;
    return active;
}

void keyboard_post_init_user(void) {
    gpio_set_pin_output(LED_POWER_PIN);
    led_power = !rgb_matrix_is_enabled();
    keep_led_power();
    transaction_register_rpc(USER_SYNC_LEDS, receive_from_other);
    set_auto_mouse_enable(true);
    use_speeds(eeconfig_read_user());
    describe_this_half();
}

bool is_mouse_record_user(uint16_t keycode, keyrecord_t *record) {
    return keycode == DRAG_SCROLL || keycode == SNIPE || keycode == SPD_DN || keycode == SPD_UP;
}

static bool layer_key_held;

static void print_key(keyrecord_t *record) {
    last_key = timer_read32();
    uprintf("KEY %u %u %u %lu\n", record->event.key.row, record->event.key.col, record->event.pressed, timer_read32());
}

// Space and Backspace are layer keys when held. With Command, Control or Option already down, what they do depends on
// what comes next instead of on time: another key uses the layer (Command, Space and L is Command+Right), and none
// makes it the shortcut (Command+Space) when it comes up, however slowly it was pressed.
bool pre_process_record_user(uint16_t keycode, keyrecord_t *record) {
    if (record->event.pressed) {
        if (held != KC_NO) {
            held_used = true;
            return true;
        }
        if (!IS_QK_LAYER_TAP(keycode) || !(get_mods() & ~MOD_MASK_SHIFT)) return true;
        held = keycode;
        held_at = record->event.key;
        held_mods = get_mods();
        held_used = false;
        print_key(record);
        layer_on(QK_LAYER_TAP_GET_LAYER(keycode));
        return false;
    }
    if (held == KC_NO || !KEYEQ(record->event.key, held_at)) return true;
    print_key(record);
    layer_off(QK_LAYER_TAP_GET_LAYER(held));
    if (!held_used) {
        // Command may have come up first.
        uint8_t missing = held_mods & ~get_mods();
        register_mods(missing);
        tap_code(QK_LAYER_TAP_GET_TAP_KEYCODE(held));
        unregister_mods(missing);
    }
    held = KC_NO;
    return false;
}

bool process_record_user(uint16_t keycode, keyrecord_t *record) {
    print_key(record);
    switch (keycode) {
        case DRAG_SCROLL: drag_scroll = record->event.pressed; return false;
        case MO(_NAV):
        case MO(_SYM): layer_key_held = record->event.pressed; break;
        // Flashing mode needs a layer key: Space or Backspace held a little long before the next letter is just
        // typing, and must not stop the keyboard. Never during a drill.
        case QK_BOOT: if (practice || !layer_key_held) return false; break;
        case SNIPE: sniping = record->event.pressed; return false;
        case SPD_DN:
        case SPD_UP:
            // Not in a drill: U and I are letters there, and a brush of the ball turns this layer on.
            if (record->event.pressed && !practice) {
                uint16_t *pct = drag_scroll ? &scroll_pct : &speed_pct;
                uint16_t  min = drag_scroll ? SCROLL_SPEED_MIN : POINTER_SPEED_MIN;
                uint16_t  max = drag_scroll ? SCROLL_SPEED_MAX : POINTER_SPEED_MAX;
                uint16_t  step = MAX(*pct / 10, 1);
                *pct = keycode == SPD_UP ? *pct + step : *pct - step;
                *pct = *pct < min ? min : *pct > max ? max : *pct;
                save_speeds();
                share_speeds = true;
                uprintf("%s %u%%\n", drag_scroll ? "SCROLLSPEED" : "SPEED", *pct);
            }
            return false;
    }
    return true;
}
