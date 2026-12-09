import { ml_dsa65 } from '@noble/post-quantum/ml-dsa.js';

globalThis.civilTrustPqc = {
  algorithm: 'ML-DSA-65',
  generateMlDsa65KeyPair() {
    const { publicKey, secretKey } = ml_dsa65.keygen();
    return { publicKey, secretKey };
  },
  signMlDsa65(message, secretKey) {
    return ml_dsa65.sign(message, secretKey);
  },
  verifyMlDsa65(message, signature, publicKey) {
    return ml_dsa65.verify(signature, message, publicKey);
  },
};
