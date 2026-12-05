import tempfile
import unittest
from pathlib import Path

from backend_env import load_backend_env


class BackendEnvTests(unittest.TestCase):
    def load(self, contents, environment=None):
        values = {} if environment is None else environment
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / ".env"
            path.write_text(contents, encoding="utf-8-sig")
            load_backend_env(path, values)
        return values

    def test_private_configuration_survives_a_fresh_process_environment(self):
        values = self.load("AXIORA_FIREBASE_PROJECT_ID=example-project\n"
                           "GOOGLE_CLOUD_PROJECT=example-project\n"
                           "GOOGLE_CLOUD_QUOTA_PROJECT=example-project\n")
        self.assertEqual(values["AXIORA_FIREBASE_PROJECT_ID"], "example-project")
        self.assertEqual(values["GOOGLE_CLOUD_QUOTA_PROJECT"], "example-project")

    def test_explicit_process_configuration_wins(self):
        self.assertEqual(self.load("API_PORT=5000", {"API_PORT": "5002"})["API_PORT"], "5002")

    def test_quotes_equals_export_and_bom_are_supported_without_evaluation(self):
        result = self.load("# ignored\nexport KEY='a=b'\nLITERAL=$(not-a-command)\nBAD-KEY=no\n")
        self.assertEqual(result["KEY"], "a=b")
        self.assertEqual(result["LITERAL"], "$(not-a-command)")
        self.assertNotIn("BAD-KEY", result)

    def test_absent_file_is_optional(self):
        result = {}
        with tempfile.TemporaryDirectory() as directory:
            load_backend_env(Path(directory) / "absent.env", result)
        self.assertEqual(result, {})


if __name__ == "__main__":
    unittest.main()
