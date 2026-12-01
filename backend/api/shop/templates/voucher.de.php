<?php
// backend/api/shop/templates/voucher.de.php — Gutscheine an den Käufer
//
// Verfügbar: $name, $invnumber, $currency, $signatur,
//            $gutscheine (nummer, description, wert)
$titel = 1 === count($gutscheine) ? 'Ihr Gutschein' : 'Ihre Gutscheine';
ob_start(); ?>
<p class="kopf">Guten Tag<?= $name ? ' '.htmlspecialchars($name) : '' ?>,</p>
<p class="text">
  vielen Dank für Ihre Zahlung zur Rechnung <strong><?= htmlspecialchars($invnumber) ?></strong>.
  <?= 1 === count($gutscheine) ? 'Ihr Gutschein liegt' : 'Ihre Gutscheine liegen' ?> als PDF im Anhang dieser Nachricht:
  ausdrucken oder weiterleiten und verschenken.
</p>
<table class="angaben">
  <?php foreach ($gutscheine as $gutschein): ?>
  <tr>
    <td style="padding-right: 16px;">Nr.&nbsp;<strong><?= htmlspecialchars((string)$gutschein['nummer']) ?></strong></td>
    <td>
      <?= htmlspecialchars((string)$gutschein['description']) ?>
      <?php if ((float)$gutschein['wert'] > 0): ?>
      <br><span style="color: #777777;">einlösbar für <?= htmlspecialchars(number_format((float)$gutschein['wert'], 2, ',', '.')) ?>&nbsp;<?= htmlspecialchars((string)$currency) ?></span>
      <?php endif; ?>
    </td>
  </tr>
  <?php endforeach; ?>
</table>
<p class="text">
  Zum Einlösen bitte den Gutschein mitbringen oder die Gutscheinnummer nennen.
</p>
<p class="text">Mit freundlichen Grüßen</p>
<?php $inhalt = ob_get_clean(); include __DIR__.'/_layout.php';
