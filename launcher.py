"""Точка входа «Сосны».

Приложение живёт в трее, поэтому запускается под pythonw.exe — без окна
консоли. Но у pythonw.exe нет ни stdout, ни stderr, и любая ошибка при
старте (битый рантайм, не установленная зависимость, сбой импорта)
молча пропадает: пользователь видит только «ничего не запускается».

Этот модуль решает обе задачи:

* добавляет корень приложения в sys.path (рядом лежат config.py, ocr.py…);
* перехватывает исключение при старте, пишет его в
  %APPDATA%\\Sosna\\logs\\startup.log и показывает окно с текстом ошибки.

Запуск:
    runtime\\pythonw.exe launcher.py     — как ярлык (тихо, но с окном об ошибке)
    runtime\\python.exe  launcher.py     — как start_sosna.bat (с консолью)
"""
import os
import sys
import traceback

APP_DIR = os.path.dirname(os.path.abspath(__file__))


def _report(exc: BaseException) -> None:
    """Показать пользователю, что именно сломалось, и записать это в лог."""
    text = "".join(traceback.format_exception(type(exc), exc, exc.__traceback__))
    log_path = None
    try:
        log_dir = os.path.join(os.environ.get("APPDATA") or APP_DIR, "Sosna", "logs")
        os.makedirs(log_dir, exist_ok=True)
        log_path = os.path.join(log_dir, "startup.log")
        with open(log_path, "a", encoding="utf-8") as fh:
            fh.write("=== %s ===\n%s\n" % (time_now(), text))
    except Exception:
        log_path = None

    hint = "Подробности: %s" % log_path if log_path else ""
    try:
        import ctypes

        ctypes.windll.user32.MessageBoxW(
            0,
            "Сосна не смогла запуститься.\n\n%s\n\n%s" % (text[-1800:], hint),
            "Сосна — ошибка запуска",
            0x10,  # MB_ICONERROR
        )
    except Exception:
        pass


def time_now() -> str:
    import time

    return time.strftime("%Y-%m-%d %H:%M:%S")


def main() -> None:
    if APP_DIR not in sys.path:
        sys.path.insert(0, APP_DIR)
    try:
        import main as sosna

        sosna.main()
    except SystemExit:
        raise
    except BaseException as exc:  # noqa: BLE001 — на старте важно любое исключение
        _report(exc)
        sys.exit(1)


if __name__ == "__main__":
    main()
