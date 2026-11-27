"""The Home Assistant summarizer turns an automation config into short, safe lines."""
import datetime
import importlib.util
import os
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
spec = importlib.util.spec_from_file_location("ha_detail", os.path.join(ROOT, "feeds", "ha_automation_detail.py"))
ha = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ha)

NOW = datetime.datetime(2026, 3, 10, 12, 0, tzinfo=datetime.timezone.utc)
STATE = {"entity_id": "automation.kitchen_motion_lights", "state": "on",
         "attributes": {"friendly_name": "Kitchen motion lights", "last_triggered": "2026-03-08T12:00:00+00:00", "mode": "restart", "id": "1"}}
CFG = {"description": "Lights on with motion after sunset",
       "triggers": [{"trigger": "state", "entity_id": "binary_sensor.kitchen_motion", "to": "on", "id": "t1"}],
       "conditions": [{"condition": "sun", "after": "sunset"}],
       "actions": [{"action": "light.turn_on", "target": {"entity_id": "light.kitchen"}},
                   {"delay": {"minutes": 5}},
                   {"choose": [{"sequence": [{"service": "light.turn_off", "data": {"entity_id": ["light.kitchen", "light.hall"]}}]}]}]}


class HaDetailTests(unittest.TestCase):
    def test_summary_lines(self):
        row = ha.summarize(STATE, CFG, NOW)
        self.assertEqual(row["days_since_last_triggered"], 2.0)
        self.assertEqual(row["ha_description"], "Lights on with motion after sunset")
        self.assertEqual(row["actions"], ["light.turn_on(light.kitchen)", 'delay {"minutes":5}', "light.turn_off(light.kitchen,light.hall)"])
        self.assertNotIn('"id"', row["triggers"][0])

    def test_secret_looking_text_is_dropped(self):
        cfg = dict(CFG, description="calls webhook with token " + "a" * 40)
        row = ha.summarize(STATE, cfg, NOW)
        self.assertNotIn("a" * 40, row["ha_description"])
        self.assertNotIn("token", row["ha_description"])

    def test_yaml_automation_without_config(self):
        row = ha.summarize(STATE, None, NOW)
        self.assertIn("config not readable", row["detail"])


if __name__ == "__main__":
    unittest.main()
