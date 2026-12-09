'use strict';
// A fake SMTP server on localhost for accounts.test.js, and a throwaway
// certificate for its TLS (made afresh on every run: no key is kept in the
// repository).
const crypto = require('node:crypto');
const net = require('node:net');
const tls = require('node:tls');

/** One DER element: tag, length, contents. */
function der(tag, ...parts) {
  const body = Buffer.concat(parts);
  const len = [];
  for (let n = body.length; n > 0; n >>= 8) len.unshift(n & 255);
  const head = body.length < 128 ? [tag, body.length] : [tag, 0x80 | len.length, ...len];
  return Buffer.concat([Buffer.from(head), body]);
}

/** A self-signed certificate for localhost and 127.0.0.1. Returns {key, cert} as PEM. */
function selfSigned() {
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const seq = (...p) => der(0x30, ...p);
  const oid = (hex) => der(0x06, Buffer.from(hex, 'hex'));
  const ecdsaSha256 = seq(oid('2a8648ce3d040302'));
  const name = seq(der(0x31, seq(oid('550403'), der(0x0c, Buffer.from('localhost')))));
  const time = (s) => der(0x17, Buffer.from(s));
  const altNames = seq(der(0x82, Buffer.from('localhost')), der(0x87, Buffer.from([127, 0, 0, 1])));
  const tbs = seq(
    der(0xa0, der(0x02, Buffer.from([2]))), // version 3
    der(0x02, Buffer.from([1])), // serial number
    ecdsaSha256,
    name, // issuer
    seq(time('200101000000Z'), time('491231235959Z')),
    name, // subject
    publicKey.export({ type: 'spki', format: 'der' }),
    der(0xa3, seq(
      seq(oid('551d11'), der(0x04, altNames)), // subjectAltName
      seq(oid('551d13'), der(0x01, Buffer.from([255])), der(0x04, seq(der(0x01, Buffer.from([255]))))), // basicConstraints
    )),
  );
  const signature = crypto.sign('sha256', tbs, privateKey);
  const cert = seq(tbs, ecdsaSha256, der(0x03, Buffer.from([0]), signature));
  return {
    key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    cert: `-----BEGIN CERTIFICATE-----\n${cert.toString('base64').match(/.{1,64}/g).join('\n')}\n-----END CERTIFICATE-----\n`,
  };
}

/**
 * Start a fake SMTP server on a random port of 127.0.0.1.
 *
 * mode: 'plain' (no TLS on offer), 'starttls' or 'tls' (TLS from the first
 * byte); key and cert for the latter two. auth: {user, pass} makes it insist
 * on AUTH. loginOnly: offer AUTH LOGIN but not PLAIN. rcpt: the reply to
 * RCPT TO (default 250). silent: accept the connection and never say a word.
 *
 * Resolves with {port, mails, seen, close}: mails are {from, to, data,
 * secure, user}; seen is every line a client sent, as {line, secure}.
 */
function fakeSmtp({ mode = 'plain', key, cert, auth = null, loginOnly = false, rcpt = 250, silent = false } = {}) {
  const mails = [];
  const seen = [];
  const sockets = new Set();

  function serve(socket, secure, greet) {
    sockets.add(socket);
    socket.on('close', () => sockets.delete(socket));
    socket.on('error', () => {});
    if (silent) return;
    const say = (line) => socket.write(`${line}\r\n`);
    let buffer = '';
    let user = null;
    let login = null; // AUTH LOGIN in progress: what has been typed so far
    let mail = null;
    let data = null;

    function onLine(line) {
      if (data) {
        if (line !== '.') {
          data.push(line.startsWith('.') ? line.slice(1) : line);
          return;
        }
        mails.push({ ...mail, data: data.join('\r\n'), secure, user });
        data = null;
        mail = null;
        say('250 2.0.0 queued');
        return;
      }
      seen.push({ line, secure });
      if (login) {
        login.push(Buffer.from(line, 'base64').toString('utf8'));
        if (login.length === 1) return say('334 UGFzc3dvcmQ6');
        const [u, p] = login;
        login = null;
        if (!auth || u !== auth.user || p !== auth.pass) return say('535 5.7.8 authentication failed');
        user = u;
        return say('235 2.7.0 welcome');
      }
      const verb = line.split(/[ :]/)[0].toUpperCase();
      if (verb === 'EHLO') {
        say('250-fake.test at your service');
        if (mode === 'starttls' && !secure) say('250-STARTTLS');
        if (auth) say(loginOnly ? '250-AUTH LOGIN' : '250-AUTH PLAIN LOGIN');
        return say('250 SIZE 1000000');
      }
      if (verb === 'STARTTLS' && mode === 'starttls' && !secure) {
        say('220 2.0.0 go ahead');
        socket.removeAllListeners('data');
        const upgraded = new tls.TLSSocket(socket, { isServer: true, secureContext: tls.createSecureContext({ key, cert }) });
        return serve(upgraded, true, false);
      }
      if (verb === 'AUTH') {
        const [, kind, arg] = line.split(' ');
        if (kind === 'LOGIN') {
          login = [];
          return say('334 VXNlcm5hbWU6');
        }
        const [, u, p] = Buffer.from(arg || '', 'base64').toString('utf8').split('\u0000');
        if (kind !== 'PLAIN' || loginOnly || !auth || u !== auth.user || p !== auth.pass) {
          return say('535 5.7.8 authentication failed');
        }
        user = u;
        return say('235 2.7.0 welcome');
      }
      if (verb === 'MAIL') {
        if (auth && !user) return say('530 5.7.0 authentication required');
        mail = { from: /<(.*)>/.exec(line)[1], to: [] };
        return say('250 2.1.0 ok');
      }
      if (verb === 'RCPT') {
        if (rcpt === 250) mail.to.push(/<(.*)>/.exec(line)[1]);
        return say(`${rcpt} ${rcpt === 250 ? '2.1.5 ok' : `5.1.1 ${line.slice(8)} no such user here`}`);
      }
      if (verb === 'DATA') {
        data = [];
        return say('354 end with a dot on a line of its own');
      }
      if (verb === 'QUIT') {
        say('221 2.0.0 bye');
        return socket.end();
      }
      return say('500 5.5.1 what?');
    }

    socket.on('data', (chunk) => {
      buffer += chunk.toString('utf8');
      for (let i = buffer.indexOf('\r\n'); i >= 0; i = buffer.indexOf('\r\n')) {
        const line = buffer.slice(0, i);
        buffer = buffer.slice(i + 2);
        onLine(line);
      }
    });
    if (greet) say('220 fake.test ESMTP');
  }

  const server = mode === 'tls'
    ? tls.createServer({ key, cert }, (s) => serve(s, true, true))
    : net.createServer((s) => serve(s, false, true));
  if (mode === 'tls') server.on('tlsClientError', () => {});
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      resolve({
        port: server.address().port,
        mails,
        seen,
        close: () => new Promise((done) => {
          for (const s of sockets) s.destroy();
          server.close(() => done());
        }),
      });
    });
  });
}

module.exports = { selfSigned, fakeSmtp };
