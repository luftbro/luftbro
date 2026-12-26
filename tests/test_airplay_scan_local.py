"""LUFTBRO_LOCAL_ONLY: test runs never find a real Apple TV."""

import asyncio
import os
import unittest
from unittest import mock

import helpers  # noqa: F401 - isolates the config dir
from luftbro import airplay


class LocalOnlyScanTest(unittest.TestCase):
    def test_scan_skips_bonjour(self):
        devices = airplay.Devices()
        with mock.patch.dict(os.environ, {"LUFTBRO_LOCAL_ONLY": "1"}), \
                mock.patch.object(airplay.pyatv, "scan", side_effect=AssertionError("scanned")), \
                mock.patch.object(devices, "probe", mock.AsyncMock()):
            found = asyncio.run(devices.scan())
        self.assertTrue(found)
        self.assertTrue(all(airplay.is_simulated(c) for c in found))


class DeviceKindTest(unittest.TestCase):
    def test_kinds(self):
        from luftbro.cast import CastDevice
        from luftbro.local_player import LocalDevice
        from luftbro.simulator import SimulatedDevice
        tv = CastDevice("55302cd2267b4ccd9d23fa9cdbd95016", "jannes rum", "192.168.1.189")
        self.assertEqual(airplay.device_kind(tv), "cast")
        self.assertEqual(airplay.device_kind(LocalDevice()), "local")
        self.assertEqual(airplay.device_kind(SimulatedDevice("good")), "simulated")
        self.assertEqual(airplay.device_kind(mock.Mock(spec=["identifier"])), "airplay")

    def test_listed_with_their_kind(self):
        from luftbro.cast import CastDevice
        devices = airplay.Devices()
        tv = CastDevice("55302cd2267b4ccd9d23fa9cdbd95016", "jannes rum", "192.168.1.189")
        devices.devices[tv.identifier] = tv
        devices.devices[devices.local.identifier] = devices.local     # as a scan adds it
        devices.reach.known["AA:BB:CC:DD:EE:FF"] = {"name": "Living Room", "address": "192.168.1.20"}
        kinds = {e["id"]: e["kind"] for e in devices.list_json()}
        self.assertEqual(kinds[tv.identifier], "cast")
        self.assertEqual(kinds["AA:BB:CC:DD:EE:FF"], "airplay")
        self.assertEqual(kinds["LOCAL:this-mac"], "local")


class PlaysVideoTest(unittest.TestCase):
    def receiver(self, features):
        service = mock.Mock(properties={"features": features})
        return mock.Mock(address="192.168.1.50", get_service=mock.Mock(return_value=service))

    def plays_video(self, features):
        with mock.patch.object(airplay, "local_address_for", return_value="192.168.1.2"):
            return airplay.plays_video(self.receiver(features))

    def test_apple_tv(self):
        self.assertTrue(self.plays_video("0x4A7FDFD5,0x3C177FDE"))

    def test_tvs_with_airplay_built_in(self):
        self.assertTrue(self.plays_video("0x7F8AD0,0x38BCF46"))     # LG OLED B5
        self.assertTrue(self.plays_video("0x7F8AD0,0x38BCB46"))     # Samsung The Frame

    def test_speakers(self):
        self.assertFalse(self.plays_video("0x445F8A00,0x801C340"))  # Sonos
