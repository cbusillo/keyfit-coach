import { BoardClock } from "./clock.js";
import { parseLine } from "./lines.js";
import { VIA_USAGE_PAGE, ViaClient } from "./via.js";

const VENDOR_ID = 0xcb00;
const PRODUCT_ID = 0x0001;
const CONSOLE_USAGE_PAGE = 0xff31;
const FILTERS = [CONSOLE_USAGE_PAGE, VIA_USAGE_PAGE].map((usagePage) => ({
    vendorId: VENDOR_ID,
    productId: PRODUCT_ID,
    usagePage,
}));

function hasUsagePage(device, usagePage) {
    return (
        device.vendorId === VENDOR_ID &&
        device.productId === PRODUCT_ID &&
        device.collections.some((collection) => collection.usagePage === usagePage)
    );
}

function isConsole(device) {
    return hasUsagePage(device, CONSOLE_USAGE_PAGE);
}

function isVia(device) {
    return hasUsagePage(device, VIA_USAGE_PAGE);
}

/**
 * @typedef {object} WebHid
 * @property {() => Promise<any[]>} getDevices
 * @property {(options: { filters: object[] }) => Promise<any[]>} requestDevice
 * @property {(type: string, listener: (event: any) => void) => void} addEventListener
 */

/** @returns {WebHid} */
function webHid() {
    return navigator["hid"];
}

export class Board extends EventTarget {
    device = null;
    via = null;
    viaDevice = null;
    pending = "";
    clock = new BoardClock();
    decoder = new TextDecoder();

    get supported() {
        return "hid" in navigator;
    }

    async reconnect() {
        await this.openAll(await webHid().getDevices());
    }

    async choose() {
        await this.openAll(await webHid().requestDevice({ filters: FILTERS }));
    }

    async openAll(devices) {
        const viaDevice = devices.find(isVia);
        if (viaDevice) {
            await this.openVia(viaDevice);
        }
        const consoleDevice = devices.find(isConsole);
        if (consoleDevice) {
            await this.open(consoleDevice);
        }
    }

    async openVia(device) {
        if (!device.opened) {
            await device.open();
        }
        this.via = new ViaClient(device);
        this.viaDevice = device;
        this.dispatchEvent(new CustomEvent("via", { detail: { available: true } }));
    }

    watchPlugging() {
        webHid().addEventListener("connect", (event) => this.openAll([event.device]));
        webHid().addEventListener("disconnect", (event) => {
            if (event.device === this.viaDevice) {
                this.via = null;
                this.viaDevice = null;
                this.dispatchEvent(new CustomEvent("via", { detail: { available: false } }));
            }
            if (event.device === this.device) {
                this.device = null;
                this.dispatchEvent(new CustomEvent("status", { detail: { connected: false } }));
            }
        });
    }

    async open(device) {
        if (!device.opened) {
            await device.open();
        }
        if (this.device !== device) {
            device.addEventListener("inputreport", (event) => this.receive(event));
        }
        this.device = device;
        this.clock = new BoardClock();
        this.dispatchEvent(new CustomEvent("status", { detail: { connected: true } }));
    }

    receive(event) {
        const pageMs = performance.now();
        const bytes = new Uint8Array(
            event.data.buffer,
            event.data.byteOffset,
            event.data.byteLength,
        );
        const end = bytes.indexOf(0);
        this.pending += this.decoder.decode(end === -1 ? bytes : bytes.subarray(0, end));
        const lines = this.pending.split("\n");
        this.pending = lines.pop();
        for (const line of lines) {
            this.emitLine(line, pageMs);
        }
    }

    emitLine(line, pageMs) {
        const parsed = parseLine(line);
        if (!parsed) {
            return;
        }
        if (Number.isFinite(parsed.boardMs)) {
            this.clock.observe(pageMs, parsed.boardMs);
        }
        this.dispatchEvent(new CustomEvent(parsed.type, { detail: { ...parsed, pageMs } }));
    }
}
