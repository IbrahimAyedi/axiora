import logging
import os
from flask import Flask, jsonify
from werkzeug.exceptions import RequestEntityTooLarge

from config import env_bool, env_int, load_env

load_env()


def create_app(test_config=None):
    app = Flask(__name__)
    app.config.update(MAX_CONTENT_LENGTH=env_int("OCR_MAX_UPLOAD_BYTES_MB", 12) * 1024 * 1024)
    if test_config:
        app.config.update(test_config)
    from api.routes import documents
    app.register_blueprint(documents)

    @app.get("/")
    def root():
        return jsonify({"ok": True, "service": "ocr"})

    @app.errorhandler(RequestEntityTooLarge)
    def too_large(_exc):
        return jsonify({"success": False, "ok": False, "code": "IMAGE_TOO_LARGE", "error": "Image exceeds the upload limit.", "retryable": False}), 413

    @app.errorhandler(Exception)
    def unexpected(exc):
        app.logger.error("Unhandled document AI error: %s", exc.__class__.__name__)
        return jsonify({"success": False, "ok": False, "code": "INTERNAL_ERROR", "error": "Internal server error.", "retryable": False}), 500
    return app


app = create_app()

if __name__ == "__main__":
    logging.basicConfig(level=getattr(logging, os.getenv("OCR_LOG_LEVEL", "INFO").upper(), logging.INFO))
    host = os.getenv("OCR_HOST", "127.0.0.1")
    debug = env_bool("OCR_DEBUG", False)
    if debug and host not in {"127.0.0.1", "localhost", "::1"}:
        raise SystemExit("Refusing non-loopback debug server.")
    app.run(host=host, port=env_int("OCR_PORT", 5050), debug=debug, load_dotenv=False)
