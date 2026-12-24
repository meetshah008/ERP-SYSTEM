const nodemailer = require('nodemailer');
const db = require('../config/db');

let transporter = null;

function getTransporter() {
  if (transporter) return transporter;

  const host = process.env.SMTP_HOST;
  const port = parseInt(process.env.SMTP_PORT || '587', 10);
  const user = process.env.SMTP_USER;
  const pass = process.env.SMTP_PASS;

  if (!host || !user || !pass) {
    return null;
  }

  transporter = nodemailer.createTransport({
    host,
    port,
    secure: port === 465,
    auth: { user, pass },
  });

  return transporter;
}

async function ensureEmailQueueTable() {
  await db.query(`
    CREATE TABLE IF NOT EXISTS EMAIL_QUEUE (
      queue_id INT AUTO_INCREMENT PRIMARY KEY,
      to_email VARCHAR(200) NOT NULL,
      subject VARCHAR(255) NOT NULL,
      text_body TEXT,
      html_body MEDIUMTEXT,
      status VARCHAR(20) NOT NULL DEFAULT 'PENDING',
      attempts INT NOT NULL DEFAULT 0,
      last_error TEXT,
      next_retry_at DATETIME NOT NULL,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      sent_at DATETIME NULL
    )
  `);
}

function isQueueableSmtpError(err) {
  const msg = String(err?.message || '').toLowerCase();
  const code = String(err?.responseCode || err?.code || '');
  return (
    code === '421' ||
    code === '450' ||
    code === '451' ||
    code === '452' ||
    code === '454' ||
    code === '550' ||
    msg.includes('limit') ||
    msg.includes('quota') ||
    msg.includes('too many') ||
    msg.includes('try again') ||
    msg.includes('timeout') ||
    msg.includes('econnreset')
  );
}

async function enqueueEmail({ to, subject, text, html, reason }) {
  try {
    await ensureEmailQueueTable();
    await db.query(
      `INSERT INTO EMAIL_QUEUE (to_email, subject, text_body, html_body, status, attempts, last_error, next_retry_at)
       VALUES (?, ?, ?, ?, 'PENDING', 0, ?, DATE_ADD(NOW(), INTERVAL 1 HOUR))`,
      [String(to).trim(), subject || 'ERP Notification', text || '', html || text || '', reason || '']
    );
    console.log('📥 Email queued for later retry:', to, subject);
  } catch (qErr) {
    console.error('❌ Failed to enqueue email:', qErr.message);
  }
}

/**
 * Common email sender used across Auth, HR Leaves, and Projects/Tasks.
 */
async function sendEmail({ to, subject, html, text, skipQueue = false }) {
  if (!to || !String(to).trim()) {
    return { sent: false, reason: 'Recipient email missing' };
  }


  // If Brevo API key is set (e.g. on Render where SMTP ports are blocked), send via HTTPS (port 443)
  const brevoKey = process.env.BREVO_API_KEY;
  if (brevoKey) {
    try {
      const senderRaw = process.env.SMTP_FROM || process.env.SMTP_USER || '';
      const match = senderRaw.match(/^(.*)<(.+)>$/);
      const sender = match
        ? { name: match[1].trim(), email: match[2].trim() }
        : { name: 'ERP', email: senderRaw.trim() };

      const resp = await fetch('https://api.brevo.com/v3/smtp/email', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'api-key': brevoKey,
        },
        body: JSON.stringify({
          sender,
          to: [{ email: String(to).trim() }],
          subject,
          textContent: text || '',
          htmlContent: html || text || '',
        }),
      });
      const data = await resp.json().catch(() => ({}));
      if (resp.ok) {
        return { sent: true, messageId: data.messageId };
      }
      const errMsg = data.message || `Brevo HTTP ${resp.status}`;
      console.error('❌ Brevo error:', errMsg);
      if (!skipQueue) {
        await enqueueEmail({ to, subject, text, html, reason: errMsg });
        return { sent: false, queued: true, reason: errMsg };
      }
      return { sent: false, reason: errMsg };
    } catch (err) {
      console.error('❌ Brevo network error:', err.message);
      if (!skipQueue && isQueueableSmtpError(err)) {
        await enqueueEmail({ to, subject, text, html, reason: err.message });
        return { sent: false, queued: true, reason: err.message };
      }
      return { sent: false, reason: err.message };
    }
  }


  const mailTransporter = getTransporter();
  if (!mailTransporter) {
    console.warn('⚠️ SMTP settings missing in .env — email skipped:', to, subject);
    return { sent: false, reason: 'SMTP not configured' };
  }

  try {
    const from = process.env.SMTP_FROM || process.env.SMTP_USER;
    const info = await mailTransporter.sendMail({
      from,
      to: String(to).trim(),
      subject,
      text: text || '',
      html: html || text || '',
    });
    return { sent: true, messageId: info.messageId };
  } catch (err) {
    console.error('❌ Email send error:', err.message);
    if (!skipQueue && isQueueableSmtpError(err)) {
      await enqueueEmail({ to, subject, text, html, reason: err.message });
      return { sent: false, queued: true, reason: err.message };
    }
    return { sent: false, reason: err.message };
  }
}

async function processEmailQueue() {
  const mailTransporter = getTransporter();
  if (!mailTransporter) return;

  try {
    await ensureEmailQueueTable();
    const [rows] = await db.query(
      `SELECT * FROM EMAIL_QUEUE
       WHERE status = 'PENDING' AND next_retry_at <= NOW()
       ORDER BY queue_id ASC
       LIMIT 20`
    );

    const from = process.env.SMTP_FROM || process.env.SMTP_USER;
    for (const row of rows) {
      try {
        await mailTransporter.sendMail({
          from,
          to: row.to_email,
          subject: row.subject,
          text: row.text_body || '',
          html: row.html_body || row.text_body || '',
        });
        await db.query(
          `UPDATE EMAIL_QUEUE SET status = 'SENT', sent_at = NOW(), last_error = NULL WHERE queue_id = ?`,
          [row.queue_id]
        );
      } catch (err) {
        const nextAttempts = (row.attempts || 0) + 1;
        if (nextAttempts >= 20 || !isQueueableSmtpError(err)) {
          await db.query(
            `UPDATE EMAIL_QUEUE SET status = 'FAILED', attempts = ?, last_error = ? WHERE queue_id = ?`,
            [nextAttempts, err.message, row.queue_id]
          );
        } else {
          await db.query(
            `UPDATE EMAIL_QUEUE
             SET attempts = ?, last_error = ?, next_retry_at = DATE_ADD(NOW(), INTERVAL 2 HOUR)
             WHERE queue_id = ?`,
            [nextAttempts, err.message, row.queue_id]
          );
        }
      }
    }
  } catch (err) {
    console.warn('⚠️ Email queue worker error:', err.message);
  }
}

function startEmailQueueWorker() {
  setTimeout(processEmailQueue, 15 * 1000);
  setInterval(processEmailQueue, 30 * 60 * 1000);
}

module.exports = { sendEmail, startEmailQueueWorker, processEmailQueue };