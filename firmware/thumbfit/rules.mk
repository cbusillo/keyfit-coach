# Add VIK configuration here (e.g. VIK_PMW3360_RIGHT=yes to use a trackball)

VIK_ENABLE = yes

POINTING_DEVICE_ENABLE = yes
POINTING_DEVICE_DRIVER = pmw3389
# Keeps a mouse button down while its key is held. Without it, the next trackball report let the button go, so J only
# clicked and nothing could be dragged.
MOUSEKEY_ENABLE = yes
include $(KEYBOARD_PATH_1)/vik/rules.mk

# Which source this was built from (flash.sh), so the coach can tell when a half is behind.
ifdef KEYFIT_BUILD
    OPT_DEFS += -DKEYFIT_BUILD=$(KEYFIT_BUILD)u
endif
