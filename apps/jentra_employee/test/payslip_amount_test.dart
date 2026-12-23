import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_employee/src/l10n/employee_strings.dart';
import 'package:jentra_employee/src/ui/employee_service_common.dart';

void main() {
  test(
    'each payslip currency uses its minimum digits without rounding pay',
    () {
      const s = EmployeeStrings('en');
      expect(payslipAmount('150020.000000', 'LKR', s), 'LKR 150,020.00');
      expect(payslipAmount('-0.000100', 'USD', s), 'USD -0.0001');
      expect(payslipAmount('1', 'JPY', s), 'JPY 1');
      expect(payslipAmount('1.5', 'BHD', s), 'BHD 1.500');
      expect(() => payslipAmount('1e5', 'LKR', s), throwsFormatException);
      for (final locale in ['en', 'si', 'ta']) {
        final amount = payslipAmount(
          '99999999999999.999999',
          'LKR',
          EmployeeStrings(locale),
        );
        expect(amount.replaceAll(',', ''), 'LKR 99999999999999.999999');
      }
    },
  );
}
