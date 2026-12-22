// Dart's own List.sort, turned into JavaScript. It leaves equal items in a
// different order than JavaScript's sort, so the app and the website would list
// trains that leave at the same minute in a different order without it.
// Copyright (c) 2011, the Dart project authors (BSD-style licence).

/** Sorts the list in place and returns it. */
export function sort(list, compare) {
  sortPart(list, 0, list.length - 1, compare);
  return list;
}

function sortPart(a, left, right, compare) {
  if ((right - left) <= 32) {
    insertionSort(a, left, right, compare);
  } else {
    quicksort(a, left, right, compare);
  }
}

function insertionSort(a, left, right, compare) {
  for (let i = left + 1; i <= right; i++) {
    let el = a[i];
    let j = i;
    while ((j > left) && (compare(a[j - 1], el) > 0)) {
      a[j] = a[j - 1];
      j--;
    }
    a[j] = el;
  }
}

function quicksort(a, left, right, compare) {
  let sixth = Math.floor((right - left + 1) / 6);
  let index1 = left + sixth;
  let index5 = right - sixth;
  let index3 = Math.floor((left + right) / 2); // The midpoint.
  let index2 = index3 - sixth;
  let index4 = index3 + sixth;

  let el1 = a[index1];
  let el2 = a[index2];
  let el3 = a[index3];
  let el4 = a[index4];
  let el5 = a[index5];
  if (compare(el1, el2) > 0) {
    let t = el1;
    el1 = el2;
    el2 = t;
  }
  if (compare(el4, el5) > 0) {
    let t = el4;
    el4 = el5;
    el5 = t;
  }
  if (compare(el1, el3) > 0) {
    let t = el1;
    el1 = el3;
    el3 = t;
  }
  if (compare(el2, el3) > 0) {
    let t = el2;
    el2 = el3;
    el3 = t;
  }
  if (compare(el1, el4) > 0) {
    let t = el1;
    el1 = el4;
    el4 = t;
  }
  if (compare(el3, el4) > 0) {
    let t = el3;
    el3 = el4;
    el4 = t;
  }
  if (compare(el2, el5) > 0) {
    let t = el2;
    el2 = el5;
    el5 = t;
  }
  if (compare(el2, el3) > 0) {
    let t = el2;
    el2 = el3;
    el3 = t;
  }
  if (compare(el4, el5) > 0) {
    let t = el4;
    el4 = el5;
    el5 = t;
  }

  let pivot1 = el2;
  let pivot2 = el4;
  a[index1] = el1;
  a[index3] = el3;
  a[index5] = el5;

  a[index2] = a[left];
  a[index4] = a[right];

  let less = left + 1; // First element in the middle partition.
  let great = right - 1; // Last element in the middle partition.

  let pivots_are_equal = (compare(pivot1, pivot2) === 0);
  if (pivots_are_equal) {
    let pivot = pivot1;
    for (let k = less; k <= great; k++) {
      let ak = a[k];
      let comp = compare(ak, pivot);
      if (comp === 0) continue;
      if (comp < 0) {
        if (k != less) {
          a[k] = a[less];
          a[less] = ak;
        }
        less++;
      } else {
        while (true) {
          comp = compare(a[great], pivot);
          if (comp > 0) {
            great--;
            continue;
          } else if (comp < 0) {
            a[k] = a[less];
            a[less++] = a[great];
            a[great--] = ak;
            break;
          } else {
            a[k] = a[great];
            a[great--] = ak;
            break;
          }
        }
      }
    }
  } else {
    for (let k = less; k <= great; k++) {
      let ak = a[k];
      let comp_pivot1 = compare(ak, pivot1);
      if (comp_pivot1 < 0) {
        if (k != less) {
          a[k] = a[less];
          a[less] = ak;
        }
        less++;
      } else {
        let comp_pivot2 = compare(ak, pivot2);
        if (comp_pivot2 > 0) {
          while (true) {
            let comp = compare(a[great], pivot2);
            if (comp > 0) {
              great--;
              if (great < k) break;
              continue;
            } else {
              comp = compare(a[great], pivot1);
              if (comp < 0) {
                a[k] = a[less];
                a[less++] = a[great];
                a[great--] = ak;
              } else {
                a[k] = a[great];
                a[great--] = ak;
              }
              break;
            }
          }
        }
      }
    }
  }
  a[left] = a[less - 1];
  a[less - 1] = pivot1;
  a[right] = a[great + 1];
  a[great + 1] = pivot2;
  sortPart(a, left, less - 2, compare);
  sortPart(a, great + 2, right, compare);

  if (pivots_are_equal) {
    return;
  }
  if (less < index1 && great > index5) {
    while (compare(a[less], pivot1) === 0) {
      less++;
    }
    while (compare(a[great], pivot2) === 0) {
      great--;
    }
    for (let k = less; k <= great; k++) {
      let ak = a[k];
      let comp_pivot1 = compare(ak, pivot1);
      if (comp_pivot1 === 0) {
        if (k != less) {
          a[k] = a[less];
          a[less] = ak;
        }
        less++;
      } else {
        let comp_pivot2 = compare(ak, pivot2);
        if (comp_pivot2 === 0) {
          while (true) {
            let comp = compare(a[great], pivot2);
            if (comp === 0) {
              great--;
              if (great < k) break;
              continue;
            } else {
              comp = compare(a[great], pivot1);
              if (comp < 0) {
                a[k] = a[less];
                a[less++] = a[great];
                a[great--] = ak;
              } else {
                a[k] = a[great];
                a[great--] = ak;
              }
              break;
            }
          }
        }
      }
    }
    sortPart(a, less, great, compare);
  } else {
    sortPart(a, less, great, compare);
  }
}
