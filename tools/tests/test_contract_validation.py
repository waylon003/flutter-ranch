import unittest

from jsonschema.exceptions import ValidationError

from tools.contract_validation import (
    load_contract,
    validate_board_record,
    validate_instance,
    validate_project_alignment,
)


def board_record():
    return {
        "record_id": "98b2edb8-553d-4e47-93b2-8fc141201c59",
        "batch_id": 12,
        "animal_id": "001234567890123",
        "time": "2026-12-10 14:30:00",
        "measured_at": None,
        "mode": 2,
        "source": 1,
        "unit": "μm",
        "stats": {
            "mean": 19.8,
            "stddev": 3.2,
            "cv": 16.16,
            "minimum": 12.4,
            "maximum": 31.5,
            "median": 19.5,
            "points": 2450,
            "bins": [2450] + [0] * 30,
        },
        "distribution": {"bin_width_um": 2.0, "bins": [2450] + [0] * 255},
        "complete": True,
        "requested": 30,
        "captured": 30,
        "analyzed": 30,
        "light": None,
        "comparison_id": "",
        "comparison_round": 0,
        "retest_group": "retest-a",
        "retest_number": 1,
        "elapsed_seconds": 43.5,
    }


class ContractValidationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.contract = load_contract()

    def test_optional_stock_and_tagged_flock_contract(self):
        flock = dict(number='A', name='A', flock_type='mixed', breed='Merino',
                     zone_id=None, health_status='unknown', status='active')
        for value in (None, 0, 200):
            validate_instance(dict(flock, quantity=value), 'FlockInput', self.contract)
        for value in (-1, 1.5, '0'):
            with self.assertRaises(ValidationError):
                validate_instance(dict(flock, quantity=value), 'FlockInput', self.contract)
        path = self.contract['paths']['/api/v1/ranches/{ranchId}/sheep']
        self.assertIn('unassigned', [p.get('name') for p in path['get']['parameters']])
        self.assertEqual(path['patch']['operationId'], 'moveSheep')

    def test_health_endpoint_is_in_the_openapi_source(self):
        validate_instance({"status": "ok"}, "HealthResponse", self.contract)
        with self.assertRaises(ValidationError):
            validate_instance({"status": "degraded"}, "HealthResponse", self.contract)

    def test_app_version_fallback_is_public_and_has_verified_platform_links(self):
        operation = self.contract["paths"]["/api/v1/system/app-version"]["get"]
        self.assertEqual(operation["security"], [])
        response = {
            "latest_version": "0.1.0+1",
            "force_update": False,
            "android_download_url": "https://download.moxton.example/ranch.apk",
            "android_sha256": "a" * 64,
            "ios_store_url": "https://apps.apple.com/app/moxton-ranch/id123456789",
        }
        validate_instance(response, "AppVersionResponse", self.contract)
        response["android_sha256"] = "not-a-checksum"
        with self.assertRaises(ValidationError):
            validate_instance(response, "AppVersionResponse", self.contract)

    def test_batch_id_is_integer_and_ack_stays_compact(self):
        schemas = self.contract["components"]["schemas"]
        self.assertEqual(schemas["SourceBatchId"]["type"], "integer")
        base, new_record = schemas["BoardRecord"]["allOf"]
        self.assertEqual(base["$ref"], "#/components/schemas/HistoricalBoardRecord")
        self.assertIn("source", new_record["required"])
        self.assertNotIn("source", schemas["HistoricalBoardRecord"]["required"])
        self.assertEqual(
            schemas["HistoricalBoardRecord"]["properties"]["batch_id"]["$ref"],
            "#/components/schemas/SourceBatchId",
        )
        self.assertEqual(
            schemas["BatchInput"]["properties"]["source_batch_id"]["$ref"],
            "#/components/schemas/SourceBatchId",
        )
        self.assertEqual(
            schemas["BoardSyncItem"]["required"],
            ["record", "batch_name", "availability", "delivery_state"],
        )
        ack_item = schemas["BoardAckInput"]["properties"]["items"]["items"]
        self.assertEqual(set(ack_item["required"]), {"record_id", "batch_id"})
        self.assertEqual(set(ack_item["properties"]), {"record_id", "batch_id", "payload_sha256"})
        self.assertEqual(
            ack_item["properties"]["batch_id"]["$ref"],
            "#/components/schemas/SourceBatchId",
        )
        self.assertNotIn("distribution", ack_item["properties"])

    def test_optional_batch_links_and_historical_filters(self):
        schemas = self.contract["components"]["schemas"]
        batch = schemas["BatchInput"]
        for key in ("zone_id", "flock_id"):
            self.assertNotIn(key, batch["required"])
            self.assertIn("null", batch["properties"][key]["type"])
        path = self.contract["paths"]["/api/v1/ranches/{ranchId}/wool-records"]
        params = {p.get("name") for p in path["get"]["parameters"]}
        self.assertTrue({"zone_id", "flock_id", "animal_id"} <= params)
        for key in ("batch_flock_id", "batch_zone_id", "current_flock_id"):
            self.assertEqual(schemas["WoolRecord"]["properties"][key]["format"], "uuid")

    def test_board_record_accepts_the_source_histogram_and_field_contract(self):
        validate_board_record(board_record(), self.contract)

    def test_board_record_rejects_bad_histogram_sum_and_step_width(self):
        bad_sum = board_record()
        bad_sum["distribution"]["bins"][0] -= 1
        with self.assertRaises((ValidationError, ValueError)):
            validate_board_record(bad_sum, self.contract)

        bad_width = board_record()
        bad_width["distribution"]["bin_width_um"] = 1.5
        with self.assertRaises((ValidationError, ValueError)):
            validate_board_record(bad_width, self.contract)

    def test_board_record_enforces_enums_and_legacy_light_range(self):
        bad_mode = board_record()
        bad_mode["mode"] = 3
        with self.assertRaises(ValidationError):
            validate_board_record(bad_mode, self.contract)

        bad_source = board_record()
        bad_source["source"] = 3
        with self.assertRaises(ValidationError):
            validate_board_record(bad_source, self.contract)

        bad_light = board_record()
        bad_light["light"] = 101
        with self.assertRaises(ValidationError):
            validate_board_record(bad_light, self.contract)

    def test_schema_accepts_name_only_zone_creation(self):
        validate_instance({"name": "North Paddock"}, "ZoneInput", self.contract)
        validate_instance(
            {"name": "North Paddock", "boundary_geojson": None},
            "ZoneInput",
            self.contract,
        )

    def test_current_spec_agrees_on_batch_and_measurement_fields(self):
        validate_project_alignment(self.contract)


if __name__ == "__main__":
    unittest.main()
