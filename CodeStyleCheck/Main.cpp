/*******************************************
 * Автор:   Сатин Владимир                 *
 * Группа:  ПИ-261                         *
 * Задание: Правила кода и проверка        *
 *          при сборке                     *
 * Вариант: 10                             *
 *******************************************/
#include <iostream>

using namespace std;

int main() {
  float monthlyPayment;
  int monthCount;
  float bonusFactor = 0.1f;
  float savedAmount = 0.0f;
  float bonusAmount;
  float totalAmount;
  int monthIndex = 0;

  // Input block
  cout << "Monthly payment: ";
  cin >> monthlyPayment;
  cout << "Month count: ";
  cin >> monthCount;

  // Calculation block
  while (monthIndex < monthCount) {
    savedAmount = savedAmount + monthlyPayment;
    ++monthIndex;
  }

  bonusAmount = savedAmount * bonusFactor;
  totalAmount = savedAmount + bonusAmount;

  // Output block
  cout << "Saved amount: " << savedAmount
       << "\nBonus: " << bonusAmount
       << "\nTotal: " << totalAmount;

  return 0;
}
