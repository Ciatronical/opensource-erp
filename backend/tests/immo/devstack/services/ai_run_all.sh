#!/usr/bin/env bash
# backend/tests/immo/devstack/services/ai_run_all.sh
#
# Alle Prüfungen des KI-Workers und des E-Rechnungs-Eingangs gegen die Entwicklungs-Umgebung (devstack.sh start).
# Mit --real zusätzlich die echten Aufrufe (höchstens 4, nur mit hinterlegtem Schlüssel in der Dev-Datenbank).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rc=0
php "$HERE/ai_mock_test.php" | tail -4 || rc=1
php "$HERE/ai_einvoice_test.php" | tail -4 || rc=1
php "$HERE/w3_worker_test.php" | tail -4 || rc=1
php "$HERE/w3_dispatch_test.php" | tail -4 || rc=1
php -d memory_limit=1024M "$HERE/w3_xml_test.php" | tail -4 || rc=1
for c in ok xxe lol bomb; do php -d memory_limit=128M "$HERE/w3_pdf_test.php" $c | tail -3 || rc=1; done
if [[ "${1:-}" == "--real" ]]; then php "$HERE/ai_real_test.php" | tail -4 || rc=1; fi
exit $rc
