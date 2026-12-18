const crypto = require('crypto');
const path = require('path');
// Nuve's dependencies are installed under nuve/node_modules.
const mongodbPath = require.resolve('mongodb', {
  paths: [path.resolve(__dirname, '../../nuve')],
});
const { MongoClient, ObjectId } = require(mongodbPath);

const [databaseUrl, suppliedId = '', suppliedKey = ''] = process.argv.slice(2);

const getOrCreateSuperService = async (services) => {
  if (Boolean(suppliedId) !== Boolean(suppliedKey)) {
    throw new Error('Both SERVID and SERVKEY must be set, or neither.');
  }

  if (!suppliedId) {
    const existing = await services.findOne({ name: 'superService' });
    if (existing) {
      if (!existing.key) {
        throw new Error('Existing superService is missing its key.');
      }
      return { id: existing._id.toString(), key: existing.key };
    }

    const key = crypto.randomBytes(16).toString('hex');
    const result = await services.insertOne({
      name: 'superService',
      key,
      rooms: [],
    });
    return { id: result.insertedId.toString(), key };
  }

  if (!/^[0-9a-f]{24}$/i.test(suppliedId)) {
    throw new Error('SERVID must be a 24-character MongoDB ObjectId.');
  }

  const id = new ObjectId(suppliedId);
  const service = {
    _id: id,
    name: 'superService',
    key: suppliedKey,
    rooms: [],
  };
  const existing = await services.findOne({
    _id: id,
    name: service.name,
    key: service.key,
  });

  if (!existing) {
    await services.insertOne(service);
  }

  return { id: id.toString(), key: suppliedKey };
};

const main = async () => {
  if (!databaseUrl) {
    throw new Error(
      'Usage: node scripts/helpers/createSuperService.js <mongodb-uri> [SERVID SERVKEY]',
    );
  }

  const client = new MongoClient(databaseUrl, { useUnifiedTopology: true });
  try {
    await client.connect();
    const service = await getOrCreateSuperService(client.db().collection('services'));
    process.stdout.write(`${service.id}\t${service.key}\n`);
  } finally {
    await client.close();
  }
};

main().catch((error) => {
  // eslint-disable-next-line no-console
  console.error(error.message);
  process.exitCode = 1;
});
