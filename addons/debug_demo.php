<?php
function add($total, $number) {
    $sum = $total + $number;
    return $sum;
}

echo "PHP debug test\n";
echo "Your name: ";
$name = trim(fgets(STDIN));
$numbers = [1, 2, 3];
$total = 0;
foreach ($numbers as $number) {
    $total = add($total, $number);
}
echo "Welcome, $name. Total is $total\n";
