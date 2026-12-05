import { listCameras, preferredCamera } from "./camera.js";

export class CameraChoice {
    constructor({ select, storageKey, role, onSwitch }) {
        Object.assign(this, { select, storageKey, role, onSwitch });
        select.addEventListener("change", () => {
            localStorage.setItem(storageKey, select.value);
            void this.onSwitch(select.value);
        });
    }

    /** @returns {?string} */
    get saved() {
        return localStorage.getItem(this.storageKey);
    }

    /** @returns {{ deviceId?: string, facingMode?: string }} */
    firstRequest() {
        const saved = this.saved;
        if (saved) {
            return { deviceId: saved };
        }
        return this.role === "front" ? { facingMode: "environment" } : {};
    }

    async fill(currentDeviceId) {
        const cameras = await listCameras();
        this.select.replaceChildren(
            ...cameras.map((camera, index) =>
                Object.assign(document.createElement("option"), {
                    value: camera.deviceId,
                    textContent: camera.label || `Camera ${index + 1}`,
                }),
            ),
        );
        this.select.value = currentDeviceId ?? "";
        const preferred = preferredCamera(cameras, this.role);
        if (!this.saved && preferred && preferred.deviceId !== currentDeviceId) {
            this.select.value = preferred.deviceId;
            localStorage.setItem(this.storageKey, preferred.deviceId);
            await this.onSwitch(preferred.deviceId);
        }
    }
}
