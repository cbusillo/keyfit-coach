// Thumb Fit v1 test keymap. Keys follow the printed caps; thumb keys are placeholders until the thumb test
// picks the best spots. See the matrix note above the keymaps.
#include QMK_KEYBOARD_H
#include "print.h"
#include "transactions.h"
#include "raw_hid.h"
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
    {XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    },
    {XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    , XXXX    },
    {KC_LSFT , KC_Z    , KC_X    , KC_C    , KC_V    , KC_B    , XXXX    },
    {KC_LGUI , KC_A    , KC_S    , KC_D    , KC_F    , KC_G    , XXXX    },
    {KC_TAB  , KC_Q    , KC_W    , KC_E    , KC_R    , KC_T    , XXXX    },
    {KC_ESC  , KC_1    , KC_2    , KC_3    , KC_4    , KC_5    , LT(_NAV, KC_SPC)},
    {KC_ESC  , KC_LGUI , MO(_NAV), KC_LSFT , KC_TAB  , XXXX    , XXXX    },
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
  [_MOUSE] = { // on by itself while the ball moves: J K L click, ; scrolls, H precision, U slower, I faster; thumb below M clicks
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
    {MS_BTN1 , ____    , ____    , ____    , ____    , ____    , ____    }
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
// Scroll speed in percent, tuned with the same two keys while ; is held. 100 was too fast (December 25).
#define SCROLL_SPEED_MIN 10
#define SCROLL_SPEED_MAX 400
static uint16_t scroll_pct = 40;
static float    move_x = 0, move_y = 0;
static float scroll_h = 0, scroll_v = 0, snipe_x = 0, snipe_y = 0;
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
// drag. In five clicks on December 25 the ball moved up to 17 counts, and in the one drag 1956; 60 is about 1 mm of roll.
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

report_mouse_t pointing_device_task_combined_user(report_mouse_t left, report_mouse_t right) {
    float lx, ly, rx, ry;
    rotate(LEFT_BALL_ANGLE, left.x, left.y, &lx, &ly);
    rotate(RIGHT_BALL_ANGLE, right.x, right.y, &rx, &ry);
#ifdef RIGHT_BALL_FLIP_Y
    ry = -ry;
#endif
    left_moved_x += lx; left_moved_y += ly; right_moved_x += rx; right_moved_y += ry;
    // The left ball is off until v2 moves it aside: thumbs on the left keys kept rolling it and switching tabs.
    // Its motion still reaches the console, so the coach can see the thumb rest on it.
    left = (report_mouse_t){0};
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

static void receive_leds(uint8_t in_length, const void *in_data, uint8_t out_length, void *out_data) {
    const led_batch_t *batch = (const led_batch_t *)in_data;
    for (uint8_t i = 0; i < batch->count && i < LEDS_PER_BATCH; i++) {
        set_led(batch->leds[i][0], batch->leds[i][1], batch->leds[i][2], batch->leds[i][3], false);
    }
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

static void set_practice(bool on) {
    if (on) practice_heard = timer_read32();
    if (on == practice) return;
    // Going quiet: the computer first sees every key up. Back to typing: whatever was held during practice is
    // dropped from the reports, so a key or button still down never reaches the computer as a press, and its
    // release changes nothing.
    if (!on) practice = false;
    clear_keyboard();
    report_mouse_t mouse = pointing_device_get_report();
    mouse.buttons = 0;
    pointing_device_set_report(mouse);
    practice = on;
    uprintf("PRACTICE %u %lu\n", on, timer_read32());
}

bool via_command_kb(uint8_t *data, uint8_t length) {
    switch (data[0]) {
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

layer_state_t layer_state_set_user(layer_state_t state) {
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
    transaction_register_rpc(USER_SYNC_LEDS, receive_leds);
    set_auto_mouse_enable(true);
    uint32_t saved = eeconfig_read_user();
    // The pointer's speed in the low half, scrolling's in the high half; 0 there from before it could be tuned.
    uint16_t pointer = saved & 0xFFFF, scroll = saved >> 16;
    if (pointer >= POINTER_SPEED_MIN && pointer <= POINTER_SPEED_MAX) speed_pct = pointer;
    if (scroll >= SCROLL_SPEED_MIN && scroll <= SCROLL_SPEED_MAX) scroll_pct = scroll;
}

bool is_mouse_record_user(uint16_t keycode, keyrecord_t *record) {
    return keycode == DRAG_SCROLL || keycode == SNIPE || keycode == SPD_DN || keycode == SPD_UP;
}

static bool layer_key_held;

static void print_key(keyrecord_t *record) {
    uprintf("KEY %u %u %u %lu\n", record->event.key.row, record->event.key.col, record->event.pressed, timer_read32());
}

// Space and Backspace are layer keys when held. With Command, Control or Option already down, what they do depends on
// what comes next instead of on time: another key uses the layer (Command, Space and L is Command+Right), and none
// makes it the shortcut (Command+Space) when it comes up, however slowly it was pressed.
bool pre_process_record_user(uint16_t keycode, keyrecord_t *record) {
    static uint16_t held = KC_NO;
    static keypos_t held_at;
    static uint8_t  held_mods;
    static bool     used;
    if (record->event.pressed) {
        if (held != KC_NO) {
            used = true;
            return true;
        }
        if (!IS_QK_LAYER_TAP(keycode) || !(get_mods() & ~MOD_MASK_SHIFT)) return true;
        held = keycode;
        held_at = record->event.key;
        held_mods = get_mods();
        used = false;
        print_key(record);
        layer_on(QK_LAYER_TAP_GET_LAYER(keycode));
        return false;
    }
    if (held == KC_NO || !KEYEQ(record->event.key, held_at)) return true;
    print_key(record);
    layer_off(QK_LAYER_TAP_GET_LAYER(held));
    if (!used) {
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
            if (record->event.pressed) {
                uint16_t *pct = drag_scroll ? &scroll_pct : &speed_pct;
                uint16_t  min = drag_scroll ? SCROLL_SPEED_MIN : POINTER_SPEED_MIN;
                uint16_t  max = drag_scroll ? SCROLL_SPEED_MAX : POINTER_SPEED_MAX;
                *pct = keycode == SPD_UP ? *pct * 5 / 4 : *pct * 4 / 5;
                *pct = *pct < min ? min : *pct > max ? max : *pct;
                eeconfig_update_user((uint32_t)scroll_pct << 16 | speed_pct);
                uprintf("%s %u%%\n", drag_scroll ? "SCROLLSPEED" : "SPEED", *pct);
            }
            return false;
    }
    return true;
}
