fun add(total: Int, number: Int): Int {
    val sum = total + number
    return sum
}

fun main() {
    println("Kotlin debug test")
    print("Your name: ")
    val name = readln()
    val numbers = listOf(1, 2, 3)
    var total = 0
    for (number in numbers) {
        total = add(total, number)
    }
    println("Welcome, $name. Total is $total")
}
