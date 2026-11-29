static int Add(int total, int number)
{
    int sum = total + number;
    return sum;
}

Console.WriteLine("C# debug test");
Console.Write("Your name: ");
string name = Console.ReadLine() ?? "";
int[] numbers = { 1, 2, 3 };
int total = 0;
foreach (int number in numbers)
{
    total = Add(total, number);
}
Console.WriteLine($"Welcome, {name}. Total is {total}");
