/// F4-09 — the From/To suggestions.
///
/// Bundled rather than fetched, for three reasons: the list is the same for
/// every tenant, a trip is very often booked at a loading point with no
/// signal, and there is no endpoint that serves it. It costs a few kilobytes
/// in the APK and works on first launch.
///
/// **Suggestions, never a closed set.** Plenty of freight moves between places
/// that will never be on this list — a mandi, a plant gate, a village. The
/// field stays free text and this only offers to complete it, so a driver
/// bound for somewhere small is never stuck.
///
/// Ordered by how much freight moves through them rather than alphabetically,
/// so the common answer is the first one offered when several match.
library;

const kIndianCities = <String>[
  // The big freight corridors first.
  'Delhi', 'Mumbai', 'Bengaluru', 'Chennai', 'Kolkata', 'Hyderabad',
  'Pune', 'Ahmedabad', 'Surat', 'Nagpur', 'Jaipur', 'Lucknow', 'Kanpur',
  'Indore', 'Bhopal', 'Ludhiana', 'Coimbatore', 'Visakhapatnam', 'Patna',
  'Vadodara', 'Nashik', 'Rajkot', 'Raipur', 'Ranchi', 'Jamshedpur',
  'Guwahati', 'Chandigarh', 'Kochi', 'Vijayawada', 'Madurai',

  // Ports and their feeder towns.
  'Mundra', 'Kandla', 'Gandhidham', 'Pipavav', 'Hazira', 'Nhava Sheva',
  'JNPT', 'Mangaluru', 'Tuticorin', 'Ennore', 'Kakinada', 'Paradip',
  'Haldia', 'Krishnapatnam', 'Dhamra', 'Karwar', 'Porbandar', 'Okha',

  // Steel, cement, coal and mineral belts.
  'Bhilai', 'Korba', 'Bilaspur', 'Durg', 'Rourkela', 'Angul', 'Jharsuguda',
  'Bokaro', 'Dhanbad', 'Asansol', 'Durgapur', 'Singrauli', 'Chandrapur',
  'Ballari', 'Hospet', 'Bellary', 'Salem', 'Trichy', 'Nalgonda',
  'Sambalpur', 'Keonjhar', 'Barbil', 'Joda', 'Rajgangpur', 'Satna',
  'Katni', 'Damoh', 'Sagar', 'Nimbahera', 'Chittorgarh', 'Beawar',
  'Pali', 'Sirohi', 'Jaisalmer', 'Bikaner', 'Kota', 'Bhilwara',

  // Manufacturing and warehousing clusters.
  'Gurugram', 'Noida', 'Ghaziabad', 'Faridabad', 'Manesar', 'Bhiwandi',
  'Panvel', 'Taloja', 'Ambernath', 'Chakan', 'Ranjangaon', 'Waluj',
  'Aurangabad', 'Sanand', 'Halol', 'Ankleshwar', 'Bharuch', 'Vapi',
  'Silvassa', 'Daman', 'Umbergaon', 'Palwal', 'Sonipat', 'Panipat',
  'Bahadurgarh', 'Rewari', 'Neemrana', 'Bhiwadi', 'Baddi', 'Parwanoo',
  'Hosur', 'Sriperumbudur', 'Oragadam', 'Ranipet', 'Vellore', 'Erode',
  'Tirupur', 'Karur', 'Hubballi', 'Belagavi', 'Davangere', 'Tumakuru',

  // Agricultural and mandi towns that move a lot of tonnage.
  'Karnal', 'Kurukshetra', 'Ambala', 'Hisar', 'Sirsa', 'Bathinda',
  'Moga', 'Jalandhar', 'Amritsar', 'Pathankot', 'Ferozepur', 'Abohar',
  'Sri Ganganagar', 'Hanumangarh', 'Alwar', 'Bharatpur', 'Mathura',
  'Agra', 'Aligarh', 'Moradabad', 'Bareilly', 'Shahjahanpur', 'Sitapur',
  'Gorakhpur', 'Varanasi', 'Allahabad', 'Prayagraj', 'Mirzapur',
  'Muzaffarpur', 'Darbhanga', 'Bhagalpur', 'Gaya', 'Purnia',

  // Everything else with real traffic, roughly by size.
  'Thane', 'Kalyan', 'Navi Mumbai', 'Solapur', 'Kolhapur', 'Sangli',
  'Satara', 'Ahmednagar', 'Jalgaon', 'Akola', 'Amravati', 'Wardha',
  'Yavatmal', 'Nanded', 'Latur', 'Beed', 'Parbhani',
  'Gwalior', 'Jabalpur', 'Ujjain', 'Dewas', 'Ratlam', 'Mandsaur',
  'Rewa', 'Chhindwara', 'Burhanpur', 'Khandwa',
  'Jodhpur', 'Ajmer', 'Udaipur', 'Sikar', 'Jhunjhunu', 'Nagaur',
  'Dehradun', 'Haridwar', 'Rudrapur', 'Haldwani', 'Kashipur', 'Roorkee',
  'Shimla', 'Solan', 'Una', 'Nalagarh', 'Jammu', 'Srinagar',
  'Meerut', 'Muzaffarnagar', 'Saharanpur', 'Bulandshahr', 'Hapur',
  'Jhansi', 'Banda', 'Etawah', 'Firozabad', 'Faizabad', 'Ayodhya',
  'Siliguri', 'Malda', 'Kharagpur', 'Bardhaman', 'Howrah', 'Barasat',
  'Cuttack', 'Bhubaneswar', 'Berhampur', 'Balasore', 'Rayagada',
  'Bhawanipatna', 'Koraput', 'Jeypore',
  'Warangal', 'Karimnagar', 'Khammam', 'Nizamabad', 'Mahbubnagar',
  'Guntur', 'Nellore', 'Tirupati', 'Kurnool', 'Anantapur', 'Kadapa',
  'Rajahmundry', 'Eluru', 'Ongole', 'Chittoor',
  'Mysuru', 'Mangalore', 'Shivamogga', 'Kalaburagi', 'Raichur', 'Bidar',
  'Thiruvananthapuram', 'Kozhikode', 'Thrissur', 'Palakkad', 'Kollam',
  'Kannur', 'Alappuzha', 'Kottayam',
  'Puducherry', 'Cuddalore', 'Thanjavur', 'Dindigul', 'Tirunelveli',
  'Nagercoil', 'Namakkal', 'Sivakasi', 'Virudhunagar',
  'Bhavnagar', 'Jamnagar', 'Junagadh', 'Anand', 'Nadiad', 'Mehsana',
  'Palanpur', 'Godhra', 'Navsari', 'Valsad', 'Morbi',
  'Bilaspur (CG)', 'Raigarh', 'Ambikapur', 'Jagdalpur', 'Rajnandgaon',
  'Dhamtari', 'Mahasamund', 'Kawardha',
  'Dimapur', 'Imphal', 'Agartala', 'Shillong', 'Aizawl', 'Itanagar',
  'Silchar', 'Jorhat', 'Dibrugarh', 'Tinsukia', 'Tezpur', 'Bongaigaon',
  'Goa', 'Panaji', 'Vasco da Gama', 'Margao',
];
