#include <iostream>
#include <string>
#include <vector>

int add(int total, int number) {
    int sum = total + number;
    return sum;
}

int main() {
    std::cout << "C++ debug test\n";
    std::cout << "Your name: ";
    std::string name;
    std::getline(std::cin, name);
    if (!name.empty() && name.back() == '\r') {
        name.pop_back();
    }
    std::vector<int> numbers = {1, 2, 3};
    int total = 0;
    for (int number : numbers) {
        total = add(total, number);
    }
    std::cout << "Welcome, " << name << ". Total is " << total << "\n";
    return 0;
}
