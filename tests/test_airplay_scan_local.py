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

    def test_a_tv_with_both_is_listed_twice_cast_first(self):
        from luftbro.cast import CastDevice
        devices = airplay.Devices()
        devices.reach.known.clear()
        tv = CastDevice("55302cd2267b4ccd9d23fa9cdbd95016", "Bedroom", "192.168.1.31")
        devices.devices[tv.identifier] = tv
        devices.reach.known["AA:01"] = {"name": "Living Room", "address": "192.168.1.20"}
        devices.reach.known["AA:02"] = {"name": "Bedroom", "address": "192.168.1.31"}
        # The AirPlay entry answers faster than anything else, and still follows.
        devices.reach.rtt = {"AA:01": 5.0, "AA:02": 1.0, tv.identifier: 9.0}
        entries = devices.list_json()
        self.assertEqual([e["id"] for e in entries], ["AA:01", tv.identifier, "AA:02"])
        self.assertEqual([e["cast_id"] for e in entries], [None, None, tv.identifier])

    def test_a_scan_keeps_both(self):
        from luftbro.cast import CastDevice
        devices = airplay.Devices()
        tv = CastDevice("55302cd2267b4ccd9d23fa9cdbd95016", "Bedroom", "192.168.1.31")
        conf = mock.Mock(identifier="AA:02", address="192.168.1.31", spec=["identifier", "address", "name"])
        with mock.patch.object(airplay, "local_only", return_value=False), \
                mock.patch.object(airplay.pyatv, "scan", mock.AsyncMock(return_value=[conf])), \
                mock.patch.object(airplay, "plays_video", return_value=True), \
                mock.patch.object(airplay, "airplay_port", return_value=7000), \
                mock.patch.object(airplay, "device_model", return_value="TV"), \
                mock.patch.object(devices, "_pairing_flags", return_value={}), \
                mock.patch.object(devices, "_storage", mock.AsyncMock()), \
                mock.patch.object(devices, "probe", mock.AsyncMock()), \
                mock.patch.object(devices, "_discover_cast", mock.AsyncMock(return_value=[tv])):
            found = asyncio.run(devices.scan())
        self.assertLessEqual({"AA:02", tv.identifier}, {c.identifier for c in found})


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
