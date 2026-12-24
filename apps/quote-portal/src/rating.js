// Demo rating engine. The factors are made up and are not actuarial advice.
// Money is held in cents to avoid floating-point drift.

export const PRODUCTS = {
  motor: { label: "Motor", ratePerMille: 38, minimum: 30000, minSum: 2000, maxSum: 250000 },
  home: { label: "Home", ratePerMille: 1.6, minimum: 18000, minSum: 50000, maxSum: 3000000 },
};

export const EXCESSES = { 250: 1.1, 500: 1.0, 1000: 0.88 };

const ageFactor = (age) => (age < 25 ? 1.6 : age < 30 ? 1.2 : age <= 70 ? 1.0 : 1.25);
const claimsFactor = (claims) => (claims === 0 ? 0.85 : 1 + claims * 0.2);

function wholeNumber(value) {
  const text = String(value ?? "").trim().replaceAll(",", "");
  return /^\d{1,9}$/.test(text) ? Number(text) : null;
}

/** Validates raw form fields. Returns { values, errors }, with errors keyed by field name. */
export function validate(input) {
  const errors = {};
  const product = Object.hasOwn(PRODUCTS, input.product ?? "") ? input.product : null;
  if (!product) errors.product = "Choose motor or home insurance.";

  const age = wholeNumber(input.age);
  if (age === null || age < 18 || age > 100) errors.age = "Enter an age from 18 to 100.";

  const sumInsured = wholeNumber(input.sumInsured);
  const { minSum, maxSum } = PRODUCTS[product ?? "motor"];
  if (sumInsured === null) {
    errors.sumInsured = "Enter the value to insure as a whole number.";
  } else if (product && (sumInsured < minSum || sumInsured > maxSum)) {
    errors.sumInsured = `Enter a value from ${minSum.toLocaleString("en")} to ${maxSum.toLocaleString("en")}.`;
  }

  const claims = wholeNumber(input.claims);
  if (claims === null || claims > 5) errors.claims = "Enter a number of claims from 0 to 5.";

  const excess = wholeNumber(input.excess);
  if (excess === null || !Object.hasOwn(EXCESSES, excess)) errors.excess = "Choose an excess amount.";

  return { values: { product, age, sumInsured, claims, excess }, errors };
}

/** Annual and monthly premium, in cents, for validated values. */
export function quote({ product, age, sumInsured, claims, excess }) {
  const { ratePerMille, minimum } = PRODUCTS[product];
  const base = sumInsured * ratePerMille / 10; // sum x rate / 1000 x 100 cents
  const loaded = base * (product === "motor" ? ageFactor(age) : 1) * claimsFactor(claims) * EXCESSES[excess];
  const annual = Math.max(minimum, Math.round(loaded));
  return { annual, monthly: Math.ceil(annual / 12) };
}
