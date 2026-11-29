import java.util.ArrayList;
import java.util.List;
import java.util.Scanner;

public class DebugTest {
    static int add(int total, int number) {
        int sum = total + number;
        return sum;
    }

    public static void main(String[] args) {
        System.out.println("Java debug test");
        System.out.print("Your name: ");
        String name = new Scanner(System.in).nextLine();
        List<Integer> numbers = new ArrayList<>();
        int total = 0;
        for (int number = 1; number <= 3; number++) {
            numbers.add(number);
            total = add(total, number);
        }
        System.out.println("Welcome, " + name + ". Total is " + total);
    }
}
