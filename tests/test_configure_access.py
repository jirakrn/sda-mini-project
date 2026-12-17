import unittest

from scripts.configure_access import access_ranges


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


if __name__ == "__main__":
    unittest.main()
