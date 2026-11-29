#include <stdio.h>
#include <string.h>

int add(int total, int number) {
    int sum = total + number;
    return sum;
}

int main(void) {
    char name[100] = "";
    int numbers[3] = {1, 2, 3};
    int total = 0;

    printf("C debug test\n");
    printf("Your name: ");
    if (fgets(name, sizeof name, stdin)) {
        name[strcspn(name, "\r\n")] = '\0';
    }
    for (int i = 0; i < 3; i++) {
        total = add(total, numbers[i]);
    }
    printf("Welcome, %s. Total is %d\n", name, total);
    return 0;
}
