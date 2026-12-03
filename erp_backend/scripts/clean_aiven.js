const mysql = require('mysql2/promise');
const path = require('path');
const dotenv = require('dotenv');

dotenv.config({ path: path.join(__dirname, '../.env') });

async function cleanDatabase() {
  let dbUrl = process.env.DATABASE_URL;
  if (dbUrl && dbUrl.includes('?')) {
    dbUrl = dbUrl.split('?')[0];
  }

  const config = dbUrl
    ? {
        uri: dbUrl,
        ssl: { rejectUnauthorized: false },
      }
    : {
        host: process.env.DB_HOST || 'mysql-3a44ae2e-erp-system.a.aivencloud.com',
        port: parseInt(process.env.DB_PORT || '11850', 10),
        user: process.env.DB_USER || 'avnadmin',
        password: process.env.DB_PASSWORD,
        database: process.env.DB_NAME || 'defaultdb',
        ssl: { rejectUnauthorized: false },
      };

  if (!dbUrl && !config.password) {
    console.error('Error: Set DATABASE_URL or DB_PASSWORD before running this script.');
    process.exit(1);
  }

  let connection;
  try {
    console.log('Connecting to MySQL...');
    connection = await mysql.createConnection(config);
    console.log('Connected! Fetching base tables...');

    const [tables] = await connection.query(
      "SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'"
    );

    if (tables.length === 0) {
      console.log('No base tables found.');
      return;
    }

    await connection.query('SET FOREIGN_KEY_CHECKS = 0');
    try {
      for (const row of tables) {
        const tableName = Object.values(row)[0];
        await connection.query(`TRUNCATE TABLE \`${tableName}\``);
        console.log(`Truncated: ${tableName}`);
      }
    } finally {
      await connection.query('SET FOREIGN_KEY_CHECKS = 1');
    }

    console.log(`Done! Cleared data from ${tables.length} tables (schema preserved).`);
  } catch (err) {
    console.error('Clean database error:', err.message);
    process.exitCode = 1;
  } finally {
    if (connection) await connection.end();
  }
}

cleanDatabase();
