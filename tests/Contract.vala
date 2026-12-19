/* Just what ContractSorter reads */
public class Contractor.Contract : Object {
    public string name { get; construct; }
    public int sort_order { get; construct; }

    public Contract (string name, int sort_order) {
        Object (name: name, sort_order: sort_order);
    }
}
