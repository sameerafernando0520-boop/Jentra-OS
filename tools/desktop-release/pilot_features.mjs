import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';

// Evidence is a local export of the reviewed project history. This utility
// never connects to the named project or consumes connection credentials.
const features = {
  '--organization-control': ['JENTRA_ORGANIZATION_CONTROL_CANDIDATE', [
    '20261118104004_organization_department_accounts.sql',
    '20261214233629_department_branch_scope.sql',
    '20261214234100_mobile_enrollment.sql',
    '20261215032424_sales_legal_entity_business_date.sql',
    '20261221000100_settlement_business_dates.sql',
    '20261221000200_supplier_payment_policy.sql',
    '20261221000300_manager_locations.sql',
    '20261221000400_group_reporting.sql',
    '20261221000500_enrollment_review.sql',
    '20261221000600_asset_sources.sql',
  ]],
  '--mobile-enrollment': ['JENTRA_MOBILE_ENROLLMENT_CANDIDATE', [
    '20261214233629_department_branch_scope.sql',
    '20261214234100_mobile_enrollment.sql',
    '20261221000500_enrollment_review.sql',
  ]],
  '--field-sales': ['FIELD_SALES_CANDIDATE_ENABLED', [
    '20261118103945_field_sales_governance.sql',
    '20261118104020_field_sales_reps.sql',
    '20261118104021_field_sales_visits.sql',
    '20261215032424_sales_legal_entity_business_date.sql',
  ]],
  '--order-confirmation': ['FIELD_SALES_EMAIL_CONFIRMATION_ENABLED', [
    '20261118103946_field_order_email_confirmation.sql',
    '20261118103947_field_confirmation_company_workspace.sql',
    '20261118103949_field_sales_mail_worker.sql',
    '20261118103951_field_sales_company_progression.sql',
    '20261215032432_field_mail_order_current_qualifier.sql',
  ]],
  '--delivery-confirmation': ['FIELD_SALES_DELIVERY_CONFIRMATION_ENABLED', [
    '20261118103952_field_sales_delivery_acknowledgement.sql',
  ]],
};

export async function resolveFeatures(app, projectRef, flags, historyFile) {
  const supported = Object.keys(features).filter(flag => {
    if (flag === '--organization-control') return app === 'desktop';
    if (flag === '--mobile-enrollment') return app !== 'desktop';
    return app !== 'employee';
  });
  const enabled = new Set(flags);
  if (!['desktop','sales','employee'].includes(app) || enabled.size !== flags.length ||
      flags.some(flag => !supported.includes(flag))) throw Error('RELEASE_ARGUMENTS_INVALID');
  if ((enabled.has('--order-confirmation') && !enabled.has('--field-sales')) ||
      (enabled.has('--delivery-confirmation') && !enabled.has('--order-confirmation')) ||
      (app === 'sales' && enabled.has('--mobile-enrollment') && !enabled.has('--field-sales'))) {
    throw Error('PILOT_FEATURE_PREREQUISITE_REQUIRED');
  }
  const defines = Object.fromEntries(supported.map(flag => [features[flag][0], enabled.has(flag)]));
  const required = [...new Set(flags.flatMap(flag => features[flag][1]))].sort();
  if (required.length) {
    if (!historyFile) throw Error('BACKEND_HISTORY_REQUIRED');
    const evidence = JSON.parse(await readFile(historyFile,'utf8'));
    if (evidence?.projectRef !== projectRef || !Array.isArray(evidence.installed) ||
        !required.every(name => evidence.installed.includes(name))) throw Error('BACKEND_HISTORY_MISMATCH');
  }
  return { defines, required };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [app, project, history, ...flags] = process.argv.slice(2);
  console.log(JSON.stringify(await resolveFeatures(app, project, flags, history)));
}
