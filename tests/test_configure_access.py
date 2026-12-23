import unittest
from unittest import mock

from scripts.configure_access import access_ranges, current_ipv4


class _FakeResponse:
    def __init__(self, body: bytes):
        self._body = body

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def read(self):
        return self._body


class AccessRangesTest(unittest.TestCase):
    def test_restricted_mode_limits_web_and_mqtt(self):
        self.assertEqual(
            access_ranges("restricted", "198.51.100.7/32"),
            {
                "web_source_ranges": ["198.51.100.7/32"],
                "mqtt_source_ranges": ["198.51.100.7/32"],
            },
        )

    def test_presentation_mode_opens_web_only(self):
        self.assertEqual(
            access_ranges("presentation", "198.51.100.7/32"),
            {
                "web_source_ranges": ["0.0.0.0/0"],
                "mqtt_source_ranges": ["198.51.100.7/32"],
            },
        )


class CurrentIpv4Test(unittest.TestCase):
    def test_returns_ipv4_cidr(self):
        with mock.patch(
            "scripts.configure_access.urlopen",
            return_value=_FakeResponse(b"198.51.100.7\n"),
        ):
            self.assertEqual(current_ipv4(), "198.51.100.7/32")

    def test_rejects_ipv6_address(self):
        with mock.patch(
            "scripts.configure_access.urlopen",
            return_value=_FakeResponse(b"2001:db8::1\n"),
        ):
            with self.assertRaises(ValueError):
                current_ipv4()

    def test_rejects_invalid_response(self):
        with mock.patch(
            "scripts.configure_access.urlopen",
            return_value=_FakeResponse(b"not-an-ip"),
        ):
            with self.assertRaises(ValueError):
                current_ipv4()


if __name__ == "__main__":
    unittest.main()
