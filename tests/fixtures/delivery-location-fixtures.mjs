/**
 * Development-only geographic fixtures copied from the Dash Express test
 * database on 2027-01-01 with explicit user approval.
 *
 * These coordinates are useful for routing adapter, distance and serviceability
 * tests. They are not verified production pickup points or customer addresses.
 * Never seed production coverage or accept production orders using this file.
 */
export const testStores = Object.freeze({
  aeCakes: Object.freeze({
    id: '5d38e5cd-3b64-4213-b8bc-51d09afef295',
    name: 'AE Cakes',
    point: Object.freeze({ latitude: -23.1165225, longitude: 30.4058075 }),
  }),
  aeFriedChicken: Object.freeze({
    id: 'bdbfac9a-47e0-4cd4-91f0-1951b5e664b9',
    name: 'AE Fried Chicken',
    point: Object.freeze({ latitude: -22.9815477, longitude: 30.4591656 }),
  }),
});

export const testDeliveryAreas = Object.freeze({
  golgotha: Object.freeze({ latitude: -22.96785, longitude: 30.45246 }),
  maungani: Object.freeze({ latitude: -22.98052, longitude: 30.42311 }),
  tshino: Object.freeze({ latitude: -23.12931, longitude: 30.3646088 }),
  vuwani: Object.freeze({ latitude: -23.12945, longitude: 30.42025 }),
  vyeboom: Object.freeze({ latitude: -23.13505, longitude: 30.40195 }),
});
