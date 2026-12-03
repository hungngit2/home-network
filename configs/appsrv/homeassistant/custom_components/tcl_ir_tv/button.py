from __future__ import annotations

from homeassistant.components.button import ButtonEntity
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import CONF_NAME
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .codes import KEYS
from .const import CONF_REMOTE, DOMAIN


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry, async_add_entities: AddEntitiesCallback) -> None:
    async_add_entities([TclIrKey(entry, key) for key in KEYS])


class TclIrKey(ButtonEntity):
    _attr_has_entity_name = True
    _attr_should_poll = False

    def __init__(self, entry: ConfigEntry, key: str) -> None:
        label, icon, enabled, code = KEYS[key]
        self._remote = entry.data[CONF_REMOTE]
        self._code = code
        self._attr_name = label
        self._attr_icon = icon
        self._attr_entity_registry_enabled_default = enabled
        self._attr_unique_id = f"{entry.entry_id}_{key}"
        self._attr_device_info = {
            "identifiers": {(DOMAIN, entry.entry_id)},
            "name": entry.data[CONF_NAME],
            "manufacturer": "TCL",
            "model": "L50P8 (IR)",
        }

    async def async_press(self) -> None:
        await self.hass.services.async_call(
            "remote", "send_command", {"entity_id": self._remote, "command": [f"b64:{self._code}"]}, blocking=True
        )
