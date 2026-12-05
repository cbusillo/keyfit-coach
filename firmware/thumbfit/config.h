// You shouldn't need to edit any of this.

#pragma once

#include "keyboards/cosmos/thumbfit/vik/config.vik.pre.h"

#define EE_HANDS

#define VIK_SPI_DRIVER   SPID1
#define VIK_SPI_SCK_PIN  GP14
#define VIK_SPI_MOSI_PIN GP15
#define VIK_SPI_MISO_PIN GP12
#define VIK_SPI_CS       GP13
#define VIK_I2C_DRIVER   I2CD1
#define VIK_I2C_SDA_PIN  GP18
#define VIK_I2C_SCL_PIN  GP19
#define VIK_GPIO_1       GP26
#define VIK_GPIO_2       GP27
#define VIK_WS2812_DI_PIN GP2

#define RP2040_BOOTLOADER_DOUBLE_TAP_RESET

#define SPLIT_USB_DETECT
#define SERIAL_USART_FULL_DUPLEX
#define SERIAL_USART_PIN_SWAP
#define SERIAL_USART_TX_PIN GP0
#define SERIAL_USART_RX_PIN GP1

#define SPI_DRIVER SPID1
#define SPI_SCK_PIN GP14
#define SPI_MISO_PIN GP12
#define SPI_MOSI_PIN GP15

#define POINTING_DEVICE_CS_PIN GP13
// #define ROTATIONAL_TRANSFORM_ANGLE 0 // Optional: Rotates the trackball
// #define POINTING_DEVICE_INVERT_X // Optional: Inverts trackball X
#define PMW33XX_CS_PIN GP13
#define PMW33XX_CPI 1600 // Trackball speed (doubled Dec 4); fine-tune with U/I on the mouse layer

#define SPLIT_POINTING_ENABLE
#define POINTING_DEVICE_COMBINED

#include "keyboards/cosmos/thumbfit/vik/config.vik.post.h"
