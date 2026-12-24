const nodemailer = require('nodemailer');

let transporter = null;

function getTransporter() {
  if (transporter) return transporter;
  const port = parseInt(process.env.SMTP_PORT || '587', 10);
  transporter = nodemailer.createTransport({
    host: process.env.SMTP_HOST,
    port,
    secure: port === 465,
    auth: {
      user: process.env.SMTP_USER,
      pass: process.env.SMTP_PASS,
    },
  });
  return transporter;
}

module.exports = async (req, res) => {
  if (req.method !== 'POST') {
    return res.status(405).json({ sent: false, reason: 'Method not allowed' });
  }

  const secret = process.env.MAIL_RELAY_SECRET;
  if (!secret || req.headers['x-relay-secret'] !== secret) {
    return res.status(401).json({ sent: false, reason: 'Unauthorized' });
  }

  const { to, subject, text, html } = req.body || {};
  if (!to || !subject) {
    return res.status(400).json({ sent: false, reason: 'to and subject are required' });
  }

  try {
    const info = await getTransporter().sendMail({
      from: process.env.SMTP_FROM || process.env.SMTP_USER,
      to: String(to).trim(),
      subject,
      text: text || '',
      html: html || text || '',
    });
    return res.status(200).json({ sent: true, messageId: info.messageId });
  } catch (err) {
    return res.status(500).json({ sent: false, reason: err.message });
  }
};